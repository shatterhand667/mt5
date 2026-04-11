# panel.mq5 — Trading Panel MT5
**Wersja 1.0**

## Opis
Expert Advisor wyświetlający panel sterowania na wykresie MT5. Umożliwia ręczne otwieranie pozycji z zarządzaniem ryzykiem, breakeven, trailing stop, częściowym zamykaniem oraz limitem dziennej straty.

## Inputy

| Parametr | Domyślnie | Opis |
|---|---|---|
| `PanelX` | 20 | Pozycja X panelu na wykresie |
| `PanelY` | 20 | Pozycja Y panelu na wykresie |
| `ScaleOverride` | 0.0 | Ręczne nadpisanie skali (0 = auto DPI) |
| `FontScaleOverride` | 1.0 | Skala czcionki (1.0 = brak skalowania) |
| `DailyLossLimit` | 0.0 | Dzienny limit straty w walucie konta (0 = wyłączony) |
| `MaxAccountRisk` | 0.0 | Maksymalne łączne ryzyko SL wszystkich pozycji (0 = wyłączony) |

## Zmienne globalne (runtime)

| Zmienna | Domyślnie | Opis |
|---|---|---|
| `currentLotSize` | 0.01 | Rozmiar lota dla nowej pozycji |
| `stopLossDollars` | 0.35 | Stop loss wyrażony w walucie konta |
| `breakevenPips` | 6.0 | Odległość breakeven w pipach |
| `maxTotalLots` | 1.00 | Maksymalna łączna ekspozycja na symbolu |
| `trailDistancePips` | 10.0 | Odległość trailing stop w pipach |
| `autoTrailThreshPips` | 5.0 | Próg zysku (pips) do aktywacji auto-trail |
| `trailingManual` | false | Trailing stop aktywowany ręcznie |
| `trailingAuto` | false | Trailing stop aktywowany automatycznie |

## Interfejs panelu

```
+----------------------------------------------------------+
| TRADING PANEL                                        [-]  |
|--------------------------|-------------------------------|
| Lot:      [  0.01 ] [Set]| [          BUY             ] |  y+24 / y+22
| Max Lots: [  1.00 ] [Set]| [         SELL             ] |  y+43 / y+49
| SL:       [  0.35 ] [Set]| [       CLOSE ALL          ] |  y+62 / y+76
| BE pip:   [   6.0 ] [Set]| [ Close 33% ]  [ Close 50% ] |  y+81 / y+103
| Risk: 523.40 / 800.00    |                               |  y+100 (tylko gdy MaxAccountRisk > 0)
|----------------------------------------------------------|  y+127
| Daily loss limit: EUR 2500.00                            |  (tylko gdy DailyLossLimit > 0)
| EURUSD | 12.5 pips=$1(@0.1) | Spr:0.3 | Lots:0.00/1.00 |
+----------------------------------------------------------+
```

### Rozmieszczenie wierszy lewej kolumny
Pitch S(19) px (edit wysokość S(16) + odstęp S(3)):
- r1 = y+S(24) — Lot
- r2 = y+S(43) — Max Lots
- r3 = y+S(62) — SL
- r4 = y+S(81) — BE pip
- r5 = y+S(100) — Risk (display-only, tylko gdy `MaxAccountRisk > 0`)

### Lewa kolumna — pola edycji
- **Lot** — rozmiar lota; Set waliduje zakres brokera
- **Max Lots** — limit łącznego wolumenu na symbolu (0.01–99.0)
- **SL** — stop loss w walucie konta; przeliczany na odległość cenową przy składaniu zlecenia
- **BE pip** — odległość w pipach do ustawienia breakeven; Set natychmiast aplikuje na wszystkich pozycjach bieżącego symbolu
- **Risk: X / Y** — aktualne łączne ryzyko SL / limit (display-only, tylko gdy `MaxAccountRisk > 0`)

### Prawa kolumna — przyciski akcji
- **BUY** — otwiera pozycję długą z obliczonym SL
- **SELL** — otwiera pozycję krótką z obliczonym SL
- **CLOSE ALL** — zamyka wszystkie pozycje na bieżącym symbolu
- **Close 33%** — zamyka 33% każdej pozycji (przy zbyt małym locie — całość)
- **Close 50%** — zamyka 50% każdej pozycji (przy zbyt małym locie — całość)

### Pasek Daily loss limit (opcjonalny)
Widoczny gdy `DailyLossLimit > 0`. Wyświetla pozostały limit w walucie konta.
Po osiągnięciu: `DAILY LOSS LIMIT REACHED`.

### Pasek info (zawsze widoczny)
Odświeżany co 100 ms. Symbol, pip value przy 0.1 lota, spread, loty/limit.
Kolor: szary → żółty (≥80% maxTotalLots) → czerwony (= limit).

## Logika tradingowa

### ExecuteTrade
1. Sprawdza `g_dailyBlocked` → blokada gdy limit dzienny osiągnięty
2. Sprawdza `GetTotalRisk() + stopLossDollars > MaxAccountRisk` → blokada gdy przekroczony limit ryzyka
3. Sprawdza pozostały wolumen (`maxTotalLots - curVol`) → auto-redukcja lota lub blokada
4. Oblicza SL: `dist = stopLossDollars / ((tickVal/tickSize) * point * lot)`
5. Składa zlecenie przez `CTrade`

### ApplyBreakevenOnce
Przesuwa SL wszystkich pozycji na bieżącym symbolu na `open ± breakevenPips`.
Wywoływana jednorazowo po kliknięciu Set przy BE pip.

### ApplyTrailing
Wywoływana co 100 ms.
- **Manual** (`trailingManual = true`) — trailing zawsze aktywny
- **Auto** (`trailingAuto = true`) — trailing gdy zysk ≥ `autoTrailThreshPips`

Trailing przesuwa SL tylko do przodu. Błąd `10025` ignorowany.

### ClosePartialPositions(percent)
Dla każdej pozycji na bieżącym symbolu:
1. `closeVol = floor(vol * percent / volStep) * volStep`
2. Jeśli `closeVol < volMin` → zamknięcie całej pozycji
3. W przeciwnym razie → `PositionClosePartial(ticket, closeVol)`

## Limit ryzyka konta (MaxAccountRisk)

### GetTotalRisk()
Sumuje ryzyko SL wszystkich pozycji na koncie (wszystkie symbole):
```
slDist = open - sl  (BUY)  lub  sl - open  (SELL)
risk   = (slDist / tickSize) * tickValue * volume
```
Pozycja z SL w zysku → ujemny `slDist` → redukuje sumę (zwalnia limit).

### EnforceSL()
Wywoływana co 100 ms gdy `MaxAccountRisk > 0`. Zamyka natychmiast każdą pozycję bez SL.

### Blokada nowych zleceń
`existingRisk + stopLossDollars > MaxAccountRisk` → zlecenie zablokowane.

## Dzienny limit straty (DailyLossLimit)

### Mechanizm
- Equity bazowe zapisywane przy starcie EA lub resecie o północy
- Co 100 ms: `loss = dayStartEquity - currentEquity`
- Gdy `loss >= g_dailyLimitLocked` → blokada + zamknięcie wszystkich pozycji na koncie

### Blokada
- BUY/SELL → **BLOCKED** (szare)
- Wszystkie pozycje zamykane przez `CloseAllPositionsAll()`
- Stan persystowany przez GlobalVariables — zmiana inputu i przeładowanie EA nie odblokowuje do północy

### GlobalVariables

| Klucz | Opis |
|---|---|
| `MF_DailyDate` | Numer dnia roku |
| `MF_DayStartEquity` | Equity bazowe |
| `MF_DailyLimitLocked` | Limit zablokowany na cały dzień |
| `MF_DailyBlocked` | 1.0 = zablokowany, 0.0 = aktywny |

Reset o północy (zmiana `day_of_year`).

## Skalowanie DPI
Auto-detekcja przez `TERMINAL_SCREEN_DPI` (bazowe 96, zakres 0.75×–3.0×).
- `S(val)` — skaluje rozmiary i pozycje
- `F(val)` — skaluje czcionki (`FontScaleOverride`)

## Wysokość panelu (dynamiczna)

`PanelFullHeight() = InfoBarOffsetY() + S(22)`

| Stan | InfoBarOffsetY |
|---|---|
| Baza | S(127) |
| `DailyLossLimit > 0` | S(127) + S(20) = S(147) |

`ContentEndY() = S(127)` — stały, niezależny od konfiguracji.

## Cykl życia

| Zdarzenie | Akcja |
|---|---|
| `OnInit` | Skala → InitDailyTracking → CreatePanel → timer 100 ms |
| `OnTimer` | CheckDailyLimit → EnforceSL → Trailing → UpdateInfoBar → UpdateDailyBar → UpdateRiskDisplay |
| `OnChartEvent` | Obsługa kliknięć; rebuild przy zmianie DPI |
| `OnDeinit` | Kill timer + usuń obiekty `MF_*` |
