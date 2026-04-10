# PoliNews

Agregator polskich newsow z analiza biasu politycznego.

## Szybki start

1. Skopiuj `.env.example` do `.env`
2. Ustaw w `.env`:
   - `ANTHROPIC_API_KEY` lub API inne dane do innego LLM
   - `POSTGRES_PASSWORD`
   - `N8N_PASSWORD`
3. Uruchom:

```powershell
.\setup.ps1
```

Skrypt:
- przygotuje `.env`
- uruchomi kontenery
- zaimportuje workflow do n8n
- zaimportuje credential PostgreSQL do n8n
- aktywuje workflow

## Adresy

- webapp: `http://localhost:8000`
- n8n: `http://localhost:5678`
- PostgreSQL: `localhost:5432`
