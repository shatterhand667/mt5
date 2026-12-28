# MT5 Trading Panel

## Architektura
- Dwa pliki EA: `panel.mq5` i `TheGuard.mq5`
- Kompilacja i testy tylko w MT5 — brak unit testów
- Logi diagnostyczne widoczne w MT5 → Toolbox → Experts

## TheGuard.mq5 — rozszerzony panel (v2.21)
Funkcje ponad `panel.mq5`:
- `DailyLossLimit` — dzienny limit straty; po przekroczeniu zamyka pozycje i blokuje BUY/SELL
- Trailing stop — manualny i auto (z progiem w pipsach)
- `MaxLots` — limit sumarycznego wolumenu
- Stan dzienny persystuje przez `GlobalVariables` (prefix `TG_`)
- Prefix obiektów GUI: `TG_`

## Kluczowe zmienne — rozróżnienie
- `stopLossDollars` — SL per-trade ustawiany w panelu GUI (używany przy otwieraniu pozycji)
- `MaxAccountRisk` — input EA, globalny limit łącznego ryzyka SL wszystkich pozycji
- Nie mylić tych dwóch — mają różne zastosowania

## Wzorce kodu
- Egzekwowanie limitów na istniejących pozycjach: `OnTradeTransaction` (typ `TRADE_TRANSACTION_POSITION`) → nie timer
- Ryzyko pozycji w $: `(slDist / tickSize) * tickVal * vol`
- Dostępne ryzyko dla pozycji: `MaxAccountRisk - GetTotalRisk() + slRiskTejPozycji`

## Wydajność MT5 — zasady
- Nigdy `Sleep()` w `OnChartEvent` — blokuje cały wątek UI terminala
- `ChartRedraw()` wywoływać maksymalnie 4×/s (timer ≥ 250ms)
- Wartości stałe sesji (`tickVal`, `tickSize`, `pipSize`, `pipStr`) cache'ować w `OnInit`, nie czytać w timerze
- `GetTotalRisk()` cache'ować z dirty flag ustawianą w `OnTradeTransaction`
- `AccountInfoDouble(ACCOUNT_EQUITY)` czytać raz na cykl timera i przekazywać jako parametr
- Timer EA panelowego: 250ms to rozsądne minimum; 100ms to za często
