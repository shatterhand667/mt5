
#include <Trade\Trade.mqh>
CTrade trade;

//+------------------------------------------------------------------+
//| INPUTS                                                            |
//+------------------------------------------------------------------+
input int    PanelX             = 20;
input int    PanelY             = 20;
input double ScaleOverride      = 0.0;   // 0 = auto DPI (positions/sizes)
input double FontScaleOverride  = 1.0;   // Font scale (1.0 = no scaling, increase if too small)
input double DailyLossLimit     = 0.0;   // Daily loss limit in account currency (0 = disabled)
input double MaxAccountRisk     = 0.0;   // Max total SL risk across all positions (0 = disabled)

//+------------------------------------------------------------------+
//| GLOBALS                                                           |
//+------------------------------------------------------------------+
string prefix = "MF_";

double currentLotSize      = 0.01;
double stopLossDollars     = 0.35;
double breakevenPips       = 6.0;
double maxTotalLots        = 1.00;

double trailDistancePips   = 10.0;
double autoTrailThreshPips = 5.0;
bool   trailingManual      = false;
bool   trailingAuto        = false;

double g_scale             = 1.0;
double g_fontScale         = 1.0;
double g_lastScale         = 0.0;
bool   g_minimized         = false;
int    g_lastPeriod        = 0;

double g_dayStartEquity    = 0.0;
double g_dailyLimitLocked  = 0.0;
bool   g_dailyBlocked      = false;
int    g_lastDay           = -1;

//+------------------------------------------------------------------+
//| PARSE: Universal number input                                     |
//+------------------------------------------------------------------+
double ParseDouble(string text)
{
    StringTrimLeft(text);
    StringTrimRight(text);
    StringReplace(text, ",", ".");
    return StringToDouble(text);
}

int ParseInt(string text)
{
    StringTrimLeft(text);
    StringTrimRight(text);
    return (int)StringToInteger(text);
}

//+------------------------------------------------------------------+
//| DPI SCALING                                                       |
//+------------------------------------------------------------------+
double GetScaleFactor()
{
    if(ScaleOverride > 0.0) return ScaleOverride;
    int dpi = (int)TerminalInfoInteger(TERMINAL_SCREEN_DPI);
    if(dpi <= 0) dpi = 96;
    double s = dpi / 96.0;
    if(s < 0.75) s = 0.75;
    if(s > 3.0)  s = 3.0;

    g_fontScale = FontScaleOverride;
    if(g_fontScale < 0.5) g_fontScale = 0.5;
    if(g_fontScale > 3.0) g_fontScale = 3.0;

    return s;
}

int S(int val) { return (int)MathRound(val * g_scale); }
int F(int val) { return (int)MathRound(val * g_fontScale); }

//+------------------------------------------------------------------+
//| PIP HELPERS                                                       |
//+------------------------------------------------------------------+
double PipSize()
{
    int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
    if(digits == 3 || digits == 5)
        return SymbolInfoDouble(_Symbol, SYMBOL_POINT) * 10.0;
    else
        return SymbolInfoDouble(_Symbol, SYMBOL_POINT);
}

double PipValue(double lots)
{
    double tickVal  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
    double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
    double ps       = PipSize();
    if(tickSize == 0 || ps == 0) return 0;
    return (ps / tickSize) * tickVal * lots;
}

//+------------------------------------------------------------------+
//| POSITION HELPERS                                                  |
//+------------------------------------------------------------------+
double GetSymbolVolume()
{
    double vol = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(PositionSelectByTicket(ticket) && PositionGetString(POSITION_SYMBOL) == _Symbol)
            vol += PositionGetDouble(POSITION_VOLUME);
    }
    return NormalizeDouble(vol, 2);
}

double GetSpreadPips()
{
    double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
    double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double ps  = PipSize();
    if(ps == 0) return 0;
    return (ask - bid) / ps;
}

//+------------------------------------------------------------------+
//| INIT / DEINIT / TIMER                                             |
//+------------------------------------------------------------------+
int OnInit()
{
    g_scale      = GetScaleFactor();
    g_lastScale  = g_scale;
    g_lastPeriod = (int)_Period;
    InitDailyTracking();
    CreatePanel();
    EventSetMillisecondTimer(100);

    double pv = PipValue(0.1);
    string pipInfo = (pv > 0) ?
        DoubleToString(1.0 / pv, 1) + " pips = $1" :
        "pip calc N/A";

    Print("Middleman's Finger v2.21 | Scale:", DoubleToString(g_scale, 2),
          " | FontScale:", DoubleToString(g_fontScale, 2),
          " | ", _Symbol,
          " | @0.1lot: ", pipInfo);
    return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
    EventKillTimer();
    ObjectsDeleteAll(0, prefix);
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest    &request,
                        const MqlTradeResult     &result)
{
    if(trans.type == TRADE_TRANSACTION_POSITION)
        EnforceSLOnPosition(trans.position);
}

void OnTimer()
{
    CheckDailyLimit();
    EnforceSL();
    if(trailingManual || trailingAuto)
        ApplyTrailing();
    UpdateInfoBar();
    UpdateDailyBar();
    UpdateRiskDisplay();
}

//+------------------------------------------------------------------+
//| CHART EVENTS                                                      |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
    if(id == CHARTEVENT_CHART_CHANGE)
    {
        double newScale    = GetScaleFactor();
        bool scaleChanged  = MathAbs(newScale - g_lastScale) > 0.01;
        bool periodChanged = ((int)_Period != g_lastPeriod);

        if(scaleChanged || periodChanged)
        {
            g_scale      = newScale;
            g_lastScale  = newScale;
            g_lastPeriod = (int)_Period;
            ObjectsDeleteAll(0, prefix);
            CreatePanel();
        }
        ApplyPanelState();
        return;
    }

    if(id != CHARTEVENT_OBJECT_CLICK) return;

    string obj = sparam;
    if(StringFind(obj, prefix) != 0) return;
    FlashButton(obj);

    //========== LEFT COLUMN ==========
    if(obj == prefix + "BtnLotOK")
    {
        double v = ParseDouble(ObjectGetString(0, prefix + "EditLot", OBJPROP_TEXT));
        if(v >= SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN) &&
           v <= SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX))
        { currentLotSize = v; Print("Lot:", DoubleToString(v, 2)); }
        else Print("ERROR: Lot outside broker range");
    }
    else if(obj == prefix + "BtnMaxLotsOK")
    {
        double v = ParseDouble(ObjectGetString(0, prefix + "EditMaxLots", OBJPROP_TEXT));
        if(v >= 0.01 && v <= 99.0) { maxTotalLots = v; Print("MaxLots:", DoubleToString(v, 2)); }
    }
    else if(obj == prefix + "BtnSLOK")
    {
        double v = ParseDouble(ObjectGetString(0, prefix + "EditSL", OBJPROP_TEXT));
        if(v >= 0) { stopLossDollars = v; Print("SL: $", DoubleToString(v, 2)); }
    }

    //========== MIDDLE COLUMN ==========
    else if(obj == prefix + "BtnBuy")
        ExecuteTrade(ORDER_TYPE_BUY);
    else if(obj == prefix + "BtnSell")
        ExecuteTrade(ORDER_TYPE_SELL);

    //========== RIGHT COLUMN ==========
    else if(obj == prefix + "BtnBESet")
    {
        double v = ParseDouble(ObjectGetString(0, prefix + "EditBE", OBJPROP_TEXT));
        if(v > 0) { breakevenPips = v; ApplyBreakevenOnce(); }
    }
    else if(obj == prefix + "BtnCloseAll")
        CloseAllPositions();
    else if(obj == prefix + "BtnClose33")
        ClosePartialPositions(0.33);
    else if(obj == prefix + "BtnClose50")
        ClosePartialPositions(0.50);
    else if(obj == prefix + "BtnMinimize")
        ToggleMinimize();

    ObjectSetInteger(0, obj, OBJPROP_STATE, false);
}

//+------------------------------------------------------------------+
//| MINIMIZE / MAXIMIZE                                               |
//+------------------------------------------------------------------+
void ApplyPanelState()
{
    string keep[] = {
        prefix + "Bg",
        prefix + "Hdr",
        prefix + "Title",
        prefix + "BtnMinimize"
    };

    int total = ObjectsTotal(0);
    for(int i = 0; i < total; i++)
    {
        string name = ObjectName(0, i);
        if(StringFind(name, prefix) != 0) continue;

        bool isKeep = false;
        for(int k = 0; k < ArraySize(keep); k++)
            if(name == keep[k]) { isKeep = true; break; }
        if(isKeep) continue;

        ObjectSetInteger(0, name, OBJPROP_TIMEFRAMES,
                         g_minimized ? OBJ_NO_PERIODS : OBJ_ALL_PERIODS);
    }

    ObjectSetInteger(0, prefix + "Bg", OBJPROP_YSIZE,
                     g_minimized ? S(20) : PanelFullHeight());
    ObjectSetString(0, prefix + "BtnMinimize", OBJPROP_TEXT,
                    g_minimized ? "+" : "-");
    ChartRedraw();
}

void ToggleMinimize()
{
    g_minimized = !g_minimized;
    ApplyPanelState();
}

//+------------------------------------------------------------------+
//| PANEL HEIGHT HELPERS                                              |
//+------------------------------------------------------------------+
int ContentEndY()     { return S(127); }
int DailyBarOffsetY() { return ContentEndY(); }
int InfoBarOffsetY()  { return ContentEndY() + (DailyLossLimit > 0 ? S(20) : 0); }
int PanelFullHeight() { return InfoBarOffsetY() + S(22); }

//+------------------------------------------------------------------+
//| PANEL LAYOUT                                                      |
//|                                                                    |
//| LEFT (inputs)            | RIGHT (buttons)                        |
//| Lot:      [edit] [Set]   | [          BUY          ]             |
//| Max Lots: [edit] [Set]   | [         SELL          ]             |
//| SL:       [edit] [Set]   | [      CLOSE ALL        ]             |
//| BE pip:   [edit] [Set]   | [ Close 33% ] [ Close 50%]           |
//| Risk: X / Y (optional)   |                                        |
//| Daily loss limit: X (optional)                                    |
//| INFO: SYMBOL | pips | Spread | Lots                               |
//+------------------------------------------------------------------+
void CreatePanel()
{
    int x = PanelX, y = PanelY;
    int w = S(290), h = PanelFullHeight();

    // Background & header
    CreateRect(prefix + "Bg", x, y, w, h, clrBlack, clrDarkSlateGray, 1);
    CreateRect(prefix + "Hdr", x, y, w, S(20), C'0,80,160', clrDarkSlateGray, 1);
    CreateLabel(prefix + "Title", x + S(5), y + S(3),
                "TRADING PANEL", clrWhite, F(9), "Arial Bold");
    CreateButton(prefix + "BtnMinimize", x + w - S(19), y + S(2), S(17), S(16),
                 g_minimized ? "+" : "-", C'0,60,130', clrWhite, F(9));

    // Anchors
    int cL  = x + S(5);    // left inputs
    int cR  = x + S(155);  // right buttons

    // Row anchors — S(3) gaps between rows (matching right column button spacing)
    int r1 = y + S(24);
    int r2 = y + S(43);
    int r3 = y + S(62);
    int r4 = y + S(81);

    int eH   = S(16);   // edit/button height for inputs
    int btnW = S(128);  // right column button width
    int btnH = S(24);   // right column button height (all equal)

    //==========================================================
    //  LEFT: 4 input rows — edits aligned at cL+S(54)
    //==========================================================
    // Row 1: Lot
    CreateLabel(prefix + "LblLot", cL, r1, "Lot:", clrWhite, F(7), "Arial");
    CreateEdit(prefix + "EditLot", cL + S(54), r1 - S(1), S(46), eH,
               DoubleToString(currentLotSize, 2));
    CreateButton(prefix + "BtnLotOK", cL + S(102), r1 - S(1), S(34), eH,
                 "Set", clrGreen, clrWhite, F(7));

    // Row 2: Max Lots
    CreateLabel(prefix + "LblMaxL", cL, r2, "Max Lots:", clrWhite, F(7), "Arial");
    CreateEdit(prefix + "EditMaxLots", cL + S(54), r2 - S(1), S(46), eH,
               DoubleToString(maxTotalLots, 2));
    CreateButton(prefix + "BtnMaxLotsOK", cL + S(102), r2 - S(1), S(34), eH,
                 "Set", clrGreen, clrWhite, F(7));

    // Row 3: SL
    CreateLabel(prefix + "LblSL", cL, r3, "SL:", clrWhite, F(7), "Arial");
    CreateEdit(prefix + "EditSL", cL + S(54), r3 - S(1), S(46), eH,
               DoubleToString(stopLossDollars, 2));
    CreateButton(prefix + "BtnSLOK", cL + S(102), r3 - S(1), S(34), eH,
                 "Set", clrGreen, clrWhite, F(7));

    // Row 4: BE pip
    CreateLabel(prefix + "LblBE", cL, r4, "BE pip:", clrWhite, F(7), "Arial");
    CreateEdit(prefix + "EditBE", cL + S(54), r4 - S(1), S(46), eH,
               DoubleToString(breakevenPips, 1));
    CreateButton(prefix + "BtnBESet", cL + S(102), r4 - S(1), S(34), eH,
                 "Set", C'255,140,0', clrWhite, F(7));

    // Row 5: Risk display (only when MaxAccountRisk enabled)
    if(MaxAccountRisk > 0)
    {
        CreateLabel(prefix + "RiskText", cL, y + S(100), "Risk: ...",
                    C'180,180,180', F(7), "Arial");
    }

    //==========================================================
    //  RIGHT: BUY / SELL / CLOSE ALL / Close 33% + Close 50%
    //==========================================================
    string buyText  = g_dailyBlocked ? "BLOCKED" : "BUY";
    string sellText = g_dailyBlocked ? "BLOCKED" : "SELL";
    color  buyClr   = g_dailyBlocked ? C'50,50,50' : C'0,150,0';
    color  sellClr  = g_dailyBlocked ? C'50,50,50' : clrCrimson;

    CreateButton(prefix + "BtnBuy",      cR, y + S(22), btnW, btnH,
                 buyText,  buyClr,  clrWhite, F(10));
    CreateButton(prefix + "BtnSell",     cR, y + S(49), btnW, btnH,
                 sellText, sellClr, clrWhite, F(10));
    CreateButton(prefix + "BtnCloseAll", cR, y + S(76), btnW, btnH,
                 "CLOSE ALL", clrDarkRed, clrWhite, F(10));

    int halfW = (btnW - S(2)) / 2;
    CreateButton(prefix + "BtnClose33", cR,               y + S(103), halfW, S(22),
                 "Close 33%", C'80,50,0', clrWhite, F(8));
    CreateButton(prefix + "BtnClose50", cR + halfW + S(2), y + S(103), halfW, S(22),
                 "Close 50%", C'80,50,0', clrWhite, F(8));

    //==========================================================
    //  DAILY LOSS BAR (only when limit is set)
    //==========================================================
    if(DailyLossLimit > 0)
    {
        int dailyY = y + DailyBarOffsetY();
        CreateRect(prefix + "DailyBg", x, dailyY, w, S(20),
                   C'30,20,20', clrDarkSlateGray, 1);
        CreateLabel(prefix + "DailyText", x + S(5), dailyY + S(4),
                    "Loading...", C'180,180,180', F(7), "Arial");
    }

    //==========================================================
    //  INFO BAR
    //==========================================================
    int infoY = y + InfoBarOffsetY();
    CreateRect(prefix + "InfoBg", x, infoY, w, S(20),
               C'20,20,30', clrDarkSlateGray, 1);
    CreateLabel(prefix + "InfoText", x + S(5), infoY + S(4),
                "Loading...", C'180,180,180', F(7), "Arial");

    ChartRedraw();
}

//+------------------------------------------------------------------+
//| UI CREATION HELPERS                                               |
//+------------------------------------------------------------------+
void CreateRect(string name, int x, int y, int w, int h,
                color bgClr, color bordClr, int bordW)
{
    ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
    ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
    ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
    ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
    ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
    ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgClr);
    ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
    ObjectSetInteger(0, name, OBJPROP_COLOR, bordClr);
    ObjectSetInteger(0, name, OBJPROP_WIDTH, bordW);
    ObjectSetInteger(0, name, OBJPROP_BACK, false);
    ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    ObjectSetInteger(0, name, OBJPROP_ZORDER, 0);
}

void CreateLabel(string name, int x, int y, string text,
                 color clr, int fSize, string font)
{
    ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
    ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
    ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
    ObjectSetString(0, name, OBJPROP_TEXT, text);
    ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
    ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fSize);
    ObjectSetString(0, name, OBJPROP_FONT, font);
    ObjectSetInteger(0, name, OBJPROP_BACK, false);
    ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    ObjectSetInteger(0, name, OBJPROP_ZORDER, 1);
}

void CreateButton(string name, int x, int y, int w, int h,
                  string text, color bgClr, color txtClr, int fSize)
{
    ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
    ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
    ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
    ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
    ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
    ObjectSetString(0, name, OBJPROP_TEXT, text);
    ObjectSetInteger(0, name, OBJPROP_COLOR, txtClr);
    ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgClr);
    ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrDarkGray);
    ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fSize);
    ObjectSetInteger(0, name, OBJPROP_BACK, false);
    ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    ObjectSetInteger(0, name, OBJPROP_ZORDER, 2);
}

void CreateEdit(string name, int x, int y, int w, int h, string text)
{
    ObjectCreate(0, name, OBJ_EDIT, 0, 0, 0);
    ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
    ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
    ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
    ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
    ObjectSetString(0, name, OBJPROP_TEXT, text);
    ObjectSetInteger(0, name, OBJPROP_COLOR, clrBlack);
    ObjectSetInteger(0, name, OBJPROP_BGCOLOR, clrWhite);
    ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrGray);
    ObjectSetInteger(0, name, OBJPROP_FONTSIZE, F(7));
    ObjectSetInteger(0, name, OBJPROP_ALIGN, ALIGN_CENTER);
    ObjectSetInteger(0, name, OBJPROP_READONLY, false);
    ObjectSetInteger(0, name, OBJPROP_BACK, false);
    ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    ObjectSetInteger(0, name, OBJPROP_ZORDER, 2);
}

void FlashButton(string name)
{
    color orig = (color)ObjectGetInteger(0, name, OBJPROP_BGCOLOR);
    ObjectSetInteger(0, name, OBJPROP_BGCOLOR, clrYellow);
    ChartRedraw();
    Sleep(50);
    ObjectSetInteger(0, name, OBJPROP_BGCOLOR, orig);
    ChartRedraw();
}

//+------------------------------------------------------------------+
//| INFO BAR                                                          |
//+------------------------------------------------------------------+
void UpdateInfoBar()
{
    double pv     = PipValue(0.1);
    double spread = GetSpreadPips();
    double vol    = GetSymbolVolume();

    string pipStr = "N/A";
    if(pv > 0)
        pipStr = DoubleToString(1.0 / pv, 1) + " pips=$1";

    string info = _Symbol
        + " | " + pipStr + "(@0.1)"
        + " | Spr:" + DoubleToString(spread, 1)
        + " | Lots:" + DoubleToString(vol, 2) + "/" + DoubleToString(maxTotalLots, 2);

    ObjectSetString(0, prefix + "InfoText", OBJPROP_TEXT, info);

    color c = C'180,180,180';
    if(vol >= maxTotalLots)          c = clrOrangeRed;
    else if(vol >= maxTotalLots*0.8) c = clrYellow;
    ObjectSetInteger(0, prefix + "InfoText", OBJPROP_COLOR, c);

    ChartRedraw();
}

//+------------------------------------------------------------------+
//| TRADE EXECUTION (volume cap + auto-reduce)                        |
//+------------------------------------------------------------------+
void ExecuteTrade(ENUM_ORDER_TYPE type)
{
    if(g_dailyBlocked)
    {
        Print("BLOCKED: Daily loss limit reached");
        return;
    }

    if(MaxAccountRisk > 0 && stopLossDollars > 0)
    {
        double existingRisk = GetTotalRisk();
        if(existingRisk + stopLossDollars > MaxAccountRisk)
        {
            Print("BLOCKED: Account risk | Existing: ", DoubleToString(existingRisk, 2),
                  " + New SL: ", DoubleToString(stopLossDollars, 2),
                  " > Limit: ", DoubleToString(MaxAccountRisk, 2));
            return;
        }
    }

    int    digits   = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
    double point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double tickVal  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
    double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
    double volStep  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    double volMin   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    double volMax   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

    double curVol   = GetSymbolVolume();
    double remain   = NormalizeDouble(maxTotalLots - curVol, 2);

    if(remain < volMin)
    {
        Print("BLOCKED: MaxLots | ", DoubleToString(curVol, 2),
              "/", DoubleToString(maxTotalLots, 2));
        return;
    }

    Print("=== ", EnumToString(type), " | Lot:", DoubleToString(currentLotSize, 2),
          " | Vol:", DoubleToString(curVol, 2),
          "/", DoubleToString(maxTotalLots, 2), " Rem:", DoubleToString(remain, 2), " ===");

    double lot = currentLotSize;
    if(lot > remain)
    {
        lot = MathFloor(remain / volStep) * volStep;
        lot = NormalizeDouble(lot, 2);
        if(lot < volMin)
        {
            Print("Remainder ", DoubleToString(remain, 2), " < minLot");
            return;
        }
        Print("Auto-reduced to ", DoubleToString(lot, 2));
    }
    if(lot > volMax) lot = volMax;

    double price = (type == ORDER_TYPE_BUY) ?
        SymbolInfoDouble(_Symbol, SYMBOL_ASK) :
        SymbolInfoDouble(_Symbol, SYMBOL_BID);

    double sl = 0;
    if(stopLossDollars > 0 && tickVal > 0 && tickSize > 0)
    {
        double pv = (tickVal / tickSize) * point * lot;
        if(pv > 0)
        {
            double dist = stopLossDollars / pv;
            sl = (type == ORDER_TYPE_BUY) ?
                price - dist * point : price + dist * point;
            sl = NormalizeDouble(sl, digits);
        }
    }

    bool ok = (type == ORDER_TYPE_BUY) ?
        trade.Buy(lot, _Symbol, 0, sl, 0) :
        trade.Sell(lot, _Symbol, 0, sl, 0);

    if(ok)
        Print("Ticket:", trade.ResultOrder(),
              " Lot:", DoubleToString(lot, 2),
              " Total:", DoubleToString(curVol + lot, 2));
    else
        Print("ERROR: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| BREAKEVEN                                                         |
//+------------------------------------------------------------------+
void ApplyBreakevenOnce()
{
    if(breakevenPips <= 0) return;

    double ps     = PipSize();
    double dist   = breakevenPips * ps;
    int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

    Print("=== B/E at ", DoubleToString(breakevenPips, 1), " pips ===");

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

        double open = PositionGetDouble(POSITION_PRICE_OPEN);
        double tp   = PositionGetDouble(POSITION_TP);
        ENUM_POSITION_TYPE pType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

        double newSL = (pType == POSITION_TYPE_BUY) ? open + dist : open - dist;
        newSL = NormalizeDouble(newSL, digits);

        if(trade.PositionModify(ticket, newSL, tp))
            Print("B/E #", ticket, " SL:", DoubleToString(newSL, digits));
        else
            Print("B/E error #", ticket, ": ", trade.ResultRetcode());
    }
}

//+------------------------------------------------------------------+
//| TRAILING STOP                                                     |
//+------------------------------------------------------------------+
void ApplyTrailing()
{
    if(trailDistancePips <= 0) return;

    double ps     = PipSize();
    double tDist  = trailDistancePips * ps;
    int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

        double open    = PositionGetDouble(POSITION_PRICE_OPEN);
        double curPr   = PositionGetDouble(POSITION_PRICE_CURRENT);
        double sl      = PositionGetDouble(POSITION_SL);
        double tp      = PositionGetDouble(POSITION_TP);
        ENUM_POSITION_TYPE pType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

        double profPips = (pType == POSITION_TYPE_BUY) ?
            (curPr - open) / ps : (open - curPr) / ps;

        bool doTrail = false;
        if(trailingManual)
            doTrail = true;
        else if(trailingAuto && autoTrailThreshPips > 0 && profPips >= autoTrailThreshPips)
            doTrail = true;

        if(!doTrail) continue;

        double idealSL = 0;
        bool   doMod   = false;

        if(pType == POSITION_TYPE_BUY)
        {
            idealSL = NormalizeDouble(curPr - tDist, digits);
            if(idealSL > open && (sl == 0 || idealSL > sl))
                doMod = true;
        }
        else
        {
            idealSL = NormalizeDouble(curPr + tDist, digits);
            if(idealSL < open && (sl == 0 || idealSL < sl))
                doMod = true;
        }

        if(doMod)
        {
            if(!trade.PositionModify(ticket, idealSL, tp))
            {
                uint err = trade.ResultRetcode();
                if(err != 10025)
                    Print("Trail err #", ticket, ": ", err);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| ACCOUNT RISK                                                      |
//+------------------------------------------------------------------+
double GetTotalRisk()
{
    double total = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;

        double sl    = PositionGetDouble(POSITION_SL);
        double open  = PositionGetDouble(POSITION_PRICE_OPEN);
        double vol   = PositionGetDouble(POSITION_VOLUME);
        string sym   = PositionGetString(POSITION_SYMBOL);
        ENUM_POSITION_TYPE pType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

        double tickVal  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
        double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
        if(tickVal == 0 || tickSize == 0) continue;

        double slDist = (pType == POSITION_TYPE_BUY) ? open - sl : sl - open;
        total += (slDist / tickSize) * tickVal * vol;
    }
    return total;
}

void EnforceSL()
{
    if(MaxAccountRisk <= 0) return;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetDouble(POSITION_SL) == 0)
        {
            Print("No SL on #", ticket, " — closing");
            trade.PositionClose(ticket);
        }
    }
}

void EnforceSLOnPosition(ulong ticket)
{
    if(MaxAccountRisk <= 0) return;
    if(!PositionSelectByTicket(ticket)) return;

    double sl   = PositionGetDouble(POSITION_SL);
    double tp   = PositionGetDouble(POSITION_TP);
    double open = PositionGetDouble(POSITION_PRICE_OPEN);
    double vol  = PositionGetDouble(POSITION_VOLUME);
    string sym  = PositionGetString(POSITION_SYMBOL);
    ENUM_POSITION_TYPE pType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
    int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);

    if(sl == 0) return;

    double tickVal  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
    double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
    if(tickVal == 0 || tickSize == 0) return;

    double slDist = (pType == POSITION_TYPE_BUY) ? open - sl : sl - open;
    double slRisk = (slDist / tickSize) * tickVal * vol;

    // ile ryzyko zostaje dla tej pozycji: MaxAccountRisk minus ryzyko pozostalych
    double otherRisk  = GetTotalRisk() - slRisk;
    double allowedRisk = MaxAccountRisk - otherRisk;

    if(slRisk > allowedRisk + 0.001)
    {
        double maxDist = (allowedRisk * tickSize) / (tickVal * vol);
        double newSL   = (pType == POSITION_TYPE_BUY)
                         ? NormalizeDouble(open - maxDist, digits)
                         : NormalizeDouble(open + maxDist, digits);
        Print("SL przekracza limit ($", DoubleToString(allowedRisk, 2),
              " pozostalo z $", DoubleToString(MaxAccountRisk, 2),
              ") na #", ticket, " — korekta SL z ", DoubleToString(sl, digits),
              " na ", DoubleToString(newSL, digits));
        trade.PositionModify(ticket, newSL, tp);
    }
}

void UpdateRiskDisplay()
{
    if(MaxAccountRisk <= 0) return;
    double risk = GetTotalRisk();
    string text = "Risk: " + DoubleToString(risk, 2)
                + " / " + DoubleToString(MaxAccountRisk, 2);
    ObjectSetString(0, prefix + "RiskText", OBJPROP_TEXT, text);
}

//+------------------------------------------------------------------+
//| DAILY LOSS LIMIT                                                  |
//+------------------------------------------------------------------+
void InitDailyTracking()
{
    if(DailyLossLimit <= 0) return;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    int today = dt.day_of_year;

    if(GlobalVariableCheck("MF_DailyDate") &&
       (int)GlobalVariableGet("MF_DailyDate") == today)
    {
        // Restore today's state — EA was reloaded mid-day
        g_lastDay          = today;
        g_dayStartEquity   = GlobalVariableGet("MF_DayStartEquity");
        g_dailyLimitLocked = GlobalVariableGet("MF_DailyLimitLocked");
        g_dailyBlocked     = (GlobalVariableGet("MF_DailyBlocked") > 0.5);

        Print("Daily tracking restored | Base: ", DoubleToString(g_dayStartEquity, 2),
              " | Limit: ", DoubleToString(g_dailyLimitLocked, 2),
              " | Blocked: ", (string)g_dailyBlocked);
    }
    else
    {
        // New day or first ever run
        g_lastDay          = today;
        g_dayStartEquity   = AccountInfoDouble(ACCOUNT_EQUITY);
        g_dailyLimitLocked = DailyLossLimit;
        g_dailyBlocked     = false;

        GlobalVariableSet("MF_DailyDate",        (double)today);
        GlobalVariableSet("MF_DayStartEquity",   g_dayStartEquity);
        GlobalVariableSet("MF_DailyLimitLocked", g_dailyLimitLocked);
        GlobalVariableSet("MF_DailyBlocked",     0.0);

        Print("Daily tracking init | Base: ", DoubleToString(g_dayStartEquity, 2),
              " | Limit: ", DoubleToString(g_dailyLimitLocked, 2));
    }
}

void CheckDailyLimit()
{
    if(DailyLossLimit <= 0) return;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);

    // Midnight reset
    if(dt.day_of_year != g_lastDay)
    {
        g_lastDay          = dt.day_of_year;
        g_dayStartEquity   = AccountInfoDouble(ACCOUNT_EQUITY);
        g_dailyLimitLocked = DailyLossLimit;
        g_dailyBlocked     = false;

        GlobalVariableSet("MF_DailyDate",        (double)g_lastDay);
        GlobalVariableSet("MF_DayStartEquity",   g_dayStartEquity);
        GlobalVariableSet("MF_DailyLimitLocked", g_dailyLimitLocked);
        GlobalVariableSet("MF_DailyBlocked",     0.0);

        UpdateTradeButtons();
        Print("Daily reset | New base: ", DoubleToString(g_dayStartEquity, 2));
        return;
    }

    if(g_dailyBlocked) return;

    double equity = AccountInfoDouble(ACCOUNT_EQUITY);
    double loss   = g_dayStartEquity - equity;

    if(loss >= g_dailyLimitLocked)
    {
        g_dailyBlocked = true;
        GlobalVariableSet("MF_DailyBlocked", 1.0);
        Print("DAILY LIMIT REACHED | Loss: ", DoubleToString(loss, 2),
              " | Limit: ", DoubleToString(g_dailyLimitLocked, 2));
        CloseAllPositionsAll();
        UpdateTradeButtons();
    }
}

void UpdateTradeButtons()
{
    if(g_dailyBlocked)
    {
        ObjectSetString(0,  prefix + "BtnBuy",  OBJPROP_TEXT,    "BLOCKED");
        ObjectSetString(0,  prefix + "BtnSell", OBJPROP_TEXT,    "BLOCKED");
        ObjectSetInteger(0, prefix + "BtnBuy",  OBJPROP_BGCOLOR, C'50,50,50');
        ObjectSetInteger(0, prefix + "BtnSell", OBJPROP_BGCOLOR, C'50,50,50');
    }
    else
    {
        ObjectSetString(0,  prefix + "BtnBuy",  OBJPROP_TEXT,    "BUY");
        ObjectSetString(0,  prefix + "BtnSell", OBJPROP_TEXT,    "SELL");
        ObjectSetInteger(0, prefix + "BtnBuy",  OBJPROP_BGCOLOR, C'0,150,0');
        ObjectSetInteger(0, prefix + "BtnSell", OBJPROP_BGCOLOR, clrCrimson);
    }
    ChartRedraw();
}

void UpdateDailyBar()
{
    if(DailyLossLimit <= 0) return;

    double equity    = AccountInfoDouble(ACCOUNT_EQUITY);
    double remaining = g_dailyLimitLocked - (g_dayStartEquity - equity);
    string cur       = AccountInfoString(ACCOUNT_CURRENCY);

    string text = g_dailyBlocked
        ? "DAILY LOSS LIMIT REACHED"
        : "Daily loss limit: " + cur + " " + DoubleToString(remaining, 2);

    ObjectSetString(0, prefix + "DailyText", OBJPROP_TEXT, text);
}

//+------------------------------------------------------------------+
//| CLOSE FUNCTIONS                                                   |
//+------------------------------------------------------------------+
void CloseAllPositionsAll()
{
    int cl = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong t = PositionGetTicket(i);
        if(PositionSelectByTicket(t))
            if(trade.PositionClose(t)) cl++;
    }
    Print("Daily limit: closed ", cl, " position(s)");
}

void ClosePartialPositions(double percent)
{
    double volStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    double volMin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    int partial = 0, full = 0;

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

        double vol      = PositionGetDouble(POSITION_VOLUME);
        double closeVol = MathFloor(vol * percent / volStep) * volStep;
        closeVol        = NormalizeDouble(closeVol, 2);

        if(closeVol < volMin)
        {
            if(trade.PositionClose(ticket)) full++;
        }
        else
        {
            if(trade.PositionClosePartial(ticket, closeVol)) partial++;
        }
    }
    Print("Close ", (int)(percent * 100), "% | Partial:", partial, " Full:", full);
}

void CloseAllPositions()
{
    int cl = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong t = PositionGetTicket(i);
        if(PositionSelectByTicket(t) && PositionGetString(POSITION_SYMBOL) == _Symbol)
            if(trade.PositionClose(t)) cl++;
    }
    Print("Closed ", cl, " on ", _Symbol);
}
//+------------------------------------------------------------------+
