#requires -Version 5.1

[CmdletBinding()]
param(
    [string]$AnthropicApiKey = "",
    [switch]$SkipInitialRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Script:RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script:EnvPath = Join-Path $Script:RepoRoot ".env"
$Script:EnvExamplePath = Join-Path $Script:RepoRoot ".env.example"
$Script:WorkflowDir = Join-Path $Script:RepoRoot "n8n\workflows"
$Script:CredentialId = "polinews-postgres-credential"
$Script:RssWorkflowId = "polinews-rss-fetcher"
$Script:BiasWorkflowId = "polinews-bias-analyzer"

Set-Location $Script:RepoRoot

function Write-Section([string]$Message) {
    Write-Host ""
    Write-Host "== $Message ==" -ForegroundColor Cyan
}

function Write-Step([string]$Message) {
    Write-Host "[setup] $Message" -ForegroundColor Yellow
}

function Write-Ok([string]$Message) {
    Write-Host "[ok] $Message" -ForegroundColor Green
}

function Write-WarnLine([string]$Message) {
    Write-Host "[warn] $Message" -ForegroundColor Yellow
}

function Write-Info([string]$Message) {
    Write-Host "[info] $Message" -ForegroundColor Gray
}

function Fail([string]$Message) {
    Write-Host "[error] $Message" -ForegroundColor Red
    exit 1
}

function Invoke-CheckedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [switch]$IgnoreExitCode
    )

    & $FilePath @Arguments
    $exitCode = $LASTEXITCODE
    if (-not $IgnoreExitCode -and $exitCode -ne 0) {
        throw "Command failed ($exitCode): $FilePath $($Arguments -join ' ')"
    }
}

function Test-CommandAvailable([string]$CommandName) {
    return $null -ne (Get-Command $CommandName -ErrorAction SilentlyContinue)
}

function New-RandomSecret([int]$ByteCount = 32) {
    $bytes = New-Object byte[] $ByteCount
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', 'A').Replace('/', 'B')
}

function Get-ExistingN8nEncryptionKey {
    $volumeName = "polinews_n8n_data"

    & docker "volume" "inspect" $volumeName *> $null
    if ($LASTEXITCODE -ne 0) {
        return ""
    }

    $configJson = & docker "run" "--rm" "--entrypoint" "cat" "-v" "${volumeName}:/data" "n8nio/n8n:latest" "/data/config" 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($configJson | Out-String))) {
        return ""
    }

    try {
        $config = ($configJson | Out-String) | ConvertFrom-Json
        if ($null -ne $config.encryptionKey) {
            return [string]$config.encryptionKey
        }
    } catch {
    }

    return ""
}

function Read-EnvFile([string]$Path) {
    $result = [ordered]@{}
    if (-not (Test-Path $Path)) {
        return $result
    }

    foreach ($line in Get-Content -Path $Path) {
        if ($line -match '^\s*$') { continue }
        if ($line -match '^\s*#') { continue }
        $parts = $line.Split('=', 2)
        if ($parts.Count -ne 2) { continue }
        $key = $parts[0].Trim()
        $value = $parts[1].Trim()
        $result[$key] = $value
    }

    return $result
}

function Set-EnvValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Value
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    if (Test-Path $Path) {
        foreach ($line in Get-Content -Path $Path) {
            $null = $lines.Add($line)
        }
    }

    $updated = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*$([regex]::Escape($Key))=") {
            $lines[$i] = "$Key=$Value"
            $updated = $true
        }
    }

    if (-not $updated) {
        $null = $lines.Add("$Key=$Value")
    }

    Set-Content -Path $Path -Value $lines -Encoding UTF8
}

function Get-EnvValue([System.Collections.IDictionary]$EnvMap, [string]$Key) {
    if ($EnvMap.Contains($Key)) {
        return [string]$EnvMap[$Key]
    }
    return ""
}

function Wait-Until {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Condition,
        [Parameter(Mandatory = $true)][string]$Description,
        [int]$TimeoutSeconds = 60,
        [int]$SleepSeconds = 2
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            if (& $Condition) {
                Write-Ok $Description
                return $true
            }
        } catch {
        }
        Start-Sleep -Seconds $SleepSeconds
    }

    return $false
}

function Wait-HttpReady {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [int[]]$AcceptedStatusCodes = @(200),
        [hashtable]$Headers = @{},
        [int]$TimeoutSeconds = 60
    )

    return Wait-Until -Description "$Uri is reachable" -TimeoutSeconds $TimeoutSeconds -Condition {
        try {
            $response = Invoke-WebRequest -Uri $Uri -Headers $Headers -UseBasicParsing -TimeoutSec 10
            return $AcceptedStatusCodes -contains [int]$response.StatusCode
        } catch {
            $statusCode = $null
            if ($_.Exception.Response) {
                $statusCode = $_.Exception.Response.StatusCode.value__
            }
            if ($null -ne $statusCode) {
                return $AcceptedStatusCodes -contains [int]$statusCode
            }
            return $false
        }
    }
}

function Get-PostgresScalar([string]$Sql, [System.Collections.IDictionary]$Config) {
    $args = @(
        "exec",
        "polinews-postgres",
        "psql",
        "-U", $Config["POSTGRES_USER"],
        "-d", $Config["POSTGRES_DB"],
        "-t",
        "-A",
        "-c", $Sql
    )
    $output = & docker @args
    if ($LASTEXITCODE -ne 0) {
        throw "psql query failed"
    }
    return ($output | Out-String).Trim()
}

function Import-N8nCredential([System.Collections.IDictionary]$Config) {
    $payload = @(
        @{
            id   = $Script:CredentialId
            name = "PoliNews PostgreSQL"
            type = "postgres"
            data = @{
                host                   = "postgres"
                database               = $Config["POSTGRES_DB"]
                user                   = $Config["POSTGRES_USER"]
                password               = $Config["POSTGRES_PASSWORD"]
                port                   = 5432
                maxConnections         = 20
                allowUnauthorizedCerts = $false
                ssl                    = "disable"
            }
        }
    )

    $tmpFile = Join-Path $env:TEMP "polinews-postgres-credential.json"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmpFile, (ConvertTo-Json -InputObject $payload -Depth 8), $utf8NoBom)

    try {
        Invoke-CheckedCommand docker @("cp", $tmpFile, "polinews-n8n:/tmp/polinews-postgres-credential.json")
        Invoke-CheckedCommand docker @("exec", "polinews-n8n", "n8n", "import:credentials", "--input=/tmp/polinews-postgres-credential.json")
        Write-Ok "n8n PostgreSQL credential imported"
    } finally {
        Invoke-CheckedCommand docker @("exec", "--user", "root", "polinews-n8n", "rm", "-f", "/tmp/polinews-postgres-credential.json") -IgnoreExitCode
        if (Test-Path $tmpFile) {
            Remove-Item -LiteralPath $tmpFile -Force
        }
    }
}

function Import-N8nWorkflows {
    $resolvedWorkflowDir = (Resolve-Path $Script:WorkflowDir).Path
    Invoke-CheckedCommand docker @("exec", "--user", "root", "polinews-n8n", "rm", "-rf", "/tmp/polinews-workflows") -IgnoreExitCode
    Invoke-CheckedCommand docker @("cp", "$resolvedWorkflowDir\.", "polinews-n8n:/tmp/polinews-workflows")
    try {
        Invoke-CheckedCommand docker @("exec", "polinews-n8n", "n8n", "import:workflow", "--separate", "--input=/tmp/polinews-workflows")
        Write-Ok "n8n workflows imported"
    } finally {
        Invoke-CheckedCommand docker @("exec", "--user", "root", "polinews-n8n", "rm", "-rf", "/tmp/polinews-workflows") -IgnoreExitCode
    }
}

function Set-N8nWorkflowState([string]$WorkflowId, [bool]$Active) {
    $activeValue = if ($Active) { "true" } else { "false" }
    Invoke-CheckedCommand docker @("exec", "polinews-n8n", "n8n", "update:workflow", "--id=$WorkflowId", "--active=$activeValue")
}

function Execute-N8nWorkflow([string]$WorkflowId, [string]$Label) {
    Write-Step "Executing $Label"
    Invoke-CheckedCommand docker @("exec", "polinews-n8n", "n8n", "execute", "--id=$WorkflowId")
    Write-Ok "$Label executed"
}

function Restart-N8n([System.Collections.IDictionary]$Config) {
    Write-Step "Restarting n8n to apply workflow activation"
    Invoke-CheckedCommand docker @("restart", "polinews-n8n")

    $basicAuth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$($Config["N8N_USER"]):$($Config["N8N_PASSWORD"])"))
    $n8nReady = Wait-HttpReady -Uri "http://localhost:5678" -AcceptedStatusCodes @(200, 302, 401, 403) -Headers @{ Authorization = "Basic $basicAuth" } -TimeoutSeconds 90
    if (-not $n8nReady) {
        Fail "n8n did not come back after restart."
    }
}

Write-Section "PoliNews setup"

Write-Step "Checking prerequisites"
if (-not (Test-CommandAvailable "docker")) {
    Fail "Docker is not installed or not available in PATH."
}
Invoke-CheckedCommand docker @("version") | Out-Null
Invoke-CheckedCommand docker @("compose", "version") | Out-Null
Write-Ok "Docker and docker compose are available"

Write-Step "Preparing .env"
if (-not (Test-Path $Script:EnvPath)) {
    if (-not (Test-Path $Script:EnvExamplePath)) {
        Fail ".env.example is missing."
    }
    Copy-Item -Path $Script:EnvExamplePath -Destination $Script:EnvPath
    Write-Ok "Created .env from .env.example"
} else {
    Write-Info ".env already exists"
}

$envConfig = Read-EnvFile $Script:EnvPath

if ([string]::IsNullOrWhiteSpace($AnthropicApiKey)) {
    $existingApiKey = Get-EnvValue $envConfig "ANTHROPIC_API_KEY"
    if ([string]::IsNullOrWhiteSpace($existingApiKey) -or $existingApiKey -like "sk-ant-api03-*...") {
        $AnthropicApiKey = Read-Host "Enter ANTHROPIC_API_KEY"
    }
}

if (-not [string]::IsNullOrWhiteSpace($AnthropicApiKey)) {
    Set-EnvValue -Path $Script:EnvPath -Key "ANTHROPIC_API_KEY" -Value $AnthropicApiKey
}

$envConfig = Read-EnvFile $Script:EnvPath

$existingN8nKey = Get-ExistingN8nEncryptionKey
$configuredN8nKey = Get-EnvValue $envConfig "N8N_ENCRYPTION_KEY"

if (-not [string]::IsNullOrWhiteSpace($existingN8nKey)) {
    if ($configuredN8nKey -ne $existingN8nKey) {
        Set-EnvValue -Path $Script:EnvPath -Key "N8N_ENCRYPTION_KEY" -Value $existingN8nKey
        Write-Ok "Synced N8N_ENCRYPTION_KEY from existing n8n volume"
    }
} elseif ([string]::IsNullOrWhiteSpace($configuredN8nKey) -or $configuredN8nKey -eq "replace-with-a-long-random-string") {
    Set-EnvValue -Path $Script:EnvPath -Key "N8N_ENCRYPTION_KEY" -Value (New-RandomSecret)
    Write-Ok "Generated N8N_ENCRYPTION_KEY"
}

$envConfig = Read-EnvFile $Script:EnvPath
$requiredKeys = @(
    "POSTGRES_DB",
    "POSTGRES_USER",
    "POSTGRES_PASSWORD",
    "N8N_USER",
    "N8N_PASSWORD",
    "N8N_ENCRYPTION_KEY",
    "ANTHROPIC_API_KEY"
)

foreach ($key in $requiredKeys) {
    $value = Get-EnvValue $envConfig $key
    if ([string]::IsNullOrWhiteSpace($value)) {
        Fail "Missing required value in .env: $key"
    }
}
Write-Ok ".env is complete"

Write-Step "Starting Docker stack"
Invoke-CheckedCommand docker @("compose", "up", "-d", "--build")
Write-Ok "Containers started"

Write-Step "Waiting for PostgreSQL"
$postgresReady = Wait-Until -Description "PostgreSQL is ready" -TimeoutSeconds 90 -Condition {
    & docker "exec" "polinews-postgres" "pg_isready" "-U" $envConfig["POSTGRES_USER"] "-d" $envConfig["POSTGRES_DB"] *> $null
    return $LASTEXITCODE -eq 0
}
if (-not $postgresReady) {
    Fail "PostgreSQL did not become ready in time."
}

Write-Step "Waiting for n8n and webapp"
$basicAuth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$($envConfig["N8N_USER"]):$($envConfig["N8N_PASSWORD"])"))
$n8nReady = Wait-HttpReady -Uri "http://localhost:5678" -AcceptedStatusCodes @(200, 302, 401, 403) -Headers @{ Authorization = "Basic $basicAuth" } -TimeoutSeconds 90
$webReady = Wait-HttpReady -Uri "http://localhost:8000/api/stats" -AcceptedStatusCodes @(200) -TimeoutSeconds 90
if (-not $n8nReady) {
    Fail "n8n is not reachable on http://localhost:5678"
}
if (-not $webReady) {
    Fail "Webapp is not reachable on http://localhost:8000"
}

Write-Step "Importing n8n credential and workflows"
Import-N8nCredential -Config $envConfig
Import-N8nWorkflows
Set-N8nWorkflowState -WorkflowId $Script:RssWorkflowId -Active $true
Set-N8nWorkflowState -WorkflowId $Script:BiasWorkflowId -Active $true
Restart-N8n -Config $envConfig
Write-Ok "n8n workflows are active"

if (-not $SkipInitialRun) {
    Write-Info "Schedule-based workflows were activated. RSS fetcher runs every 30 minutes and bias analyzer every 15 minutes."
    Write-Info "If you need an immediate run, open n8n UI and execute the workflows manually."
}

$articleCount = Get-PostgresScalar -Sql "SELECT COUNT(*) FROM articles;" -Config $envConfig
$analysisCount = Get-PostgresScalar -Sql "SELECT COUNT(*) FROM bias_analysis;" -Config $envConfig

Write-Section "Done"
Write-Host "Webapp:     http://localhost:8000" -ForegroundColor White
Write-Host "n8n:        http://localhost:5678" -ForegroundColor White
Write-Host "n8n login:  $($envConfig["N8N_USER"]) / $($envConfig["N8N_PASSWORD"])" -ForegroundColor White
Write-Host "Articles:   $articleCount" -ForegroundColor White
Write-Host "Analyses:   $analysisCount" -ForegroundColor White
Write-Host ""
Write-Host "To stop everything:" -ForegroundColor Cyan
Write-Host "docker compose down" -ForegroundColor Gray
