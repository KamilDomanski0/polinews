// Aktualizacja etykiety suwaka bias
function updateBiasLabel() {
    const min = document.getElementById('biasMin');
    const max = document.getElementById('biasMax');
    const label = document.getElementById('biasLabel');
    if (!min || !max || !label) return;

    let minVal = parseFloat(min.value);
    let maxVal = parseFloat(max.value);

    // Upewnij się że min <= max
    if (minVal > maxVal) {
        if (this === min) max.value = minVal;
        else min.value = maxVal;
        minVal = parseFloat(min.value);
        maxVal = parseFloat(max.value);
    }

    label.textContent = `${minVal} — ${maxVal}`;
}

// Auto-submit przy zmianie selectów
document.addEventListener('DOMContentLoaded', () => {
    const selects = document.querySelectorAll('.filters-form select');
    selects.forEach(sel => {
        sel.addEventListener('change', () => {
            document.getElementById('filtersForm')?.submit();
        });
    });

    updateBiasLabel();
});
