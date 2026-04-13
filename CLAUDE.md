# MT5 Trading Panel

## Architektura
- Jeden plik: `panel.mq5` (EA dla MetaTrader 5)
- Kompilacja i testy tylko w MT5 — brak unit testów
- Logi diagnostyczne widoczne w MT5 → Toolbox → Experts

## Kluczowe zmienne — rozróżnienie
- `stopLossDollars` — SL per-trade ustawiany w panelu GUI (używany przy otwieraniu pozycji)
- `MaxAccountRisk` — input EA, globalny limit łącznego ryzyka SL wszystkich pozycji
- Nie mylić tych dwóch — mają różne zastosowania

## Wzorce kodu
- Egzekwowanie limitów na istniejących pozycjach: `OnTradeTransaction` (typ `TRADE_TRANSACTION_POSITION`) → nie timer
- Ryzyko pozycji w $: `(slDist / tickSize) * tickVal * vol`
- Dostępne ryzyko dla pozycji: `MaxAccountRisk - GetTotalRisk() + slRiskTejPozycji`
