//+------------------------------------------------------------------+
//| botoesdockinkingctr2026.05.07kai_DAILY_PL.mq5                    |
//| Painel MT5 multiativo + Max Loss + UNLOCK + Daily Profit         |
//| Computa posições do painel e manuais MT5                         |
//+------------------------------------------------------------------+
#property strict
#property version "2.30"

#include <Trade/Trade.mqh>
CTrade trade;

//============================ DOCKING ===============================
enum ENUM_PANEL_DOCK
{
   DOCK_BELOW_NATIVE_BUTTONS = 0,
   DOCK_TOP_LEFT             = 1,
   DOCK_TOP_RIGHT            = 2,
   DOCK_BOTTOM_LEFT          = 3,
   DOCK_BOTTOM_RIGHT         = 4,
   DOCK_CUSTOM               = 5
};

//============================ INPUTS ===============================
input string PanelTitle = "SCALPER PANEL MT5";

input ENUM_PANEL_DOCK PanelDockMode = DOCK_BELOW_NATIVE_BUTTONS;

input int PanelMarginX = 10;
input int PanelMarginY = 10;

input int PanelX      = 10;
input int PanelY      = 115;
input int PanelWidth  = 285;
input int PanelHeight = 600;

input int  MagicNumber            = 777;
input bool UseMagicFilter         = true;
input bool IncludeManualPositions = true;
input bool OnlyCurrentSymbol      = true;

input double TradeLot         = 0.01;
input double DefaultTP_Points = 500;
input double DefaultSL_Points = 350;
input int    SlippagePoints   = 20;

input double BreakEvenOffsetPoints = 0;
input bool   BreakEvenOnlyProfit   = true;

// Controle de perda maxima
input bool   EnableMaxLossControl     = true;
input double MaxLossPercent           = 5.0;
input bool   CloseAllWhenMaxLossHit   = true;
input bool   BlockNewOrdersAfterLoss  = true;

input ENUM_TIMEFRAMES SignalTF = PERIOD_CURRENT;
input int FastEMA   = 9;
input int SlowEMA   = 21;
input int RSIPeriod = 14;

//============================ GLOBALS ===============================
string P = "";

bool EA_Paused        = false;
bool TP_Disabled      = false;
bool MaxLossTriggered = false;

int emaFastHandle = INVALID_HANDLE;
int emaSlowHandle = INVALID_HANDLE;
int rsiHandle     = INVALID_HANDLE;

color ColorPanel      = C'20,20,20';
color ColorBox        = C'28,28,28';
color ColorBorder     = C'80,80,80';
color ColorGold       = C'255,190,0';
color ColorGreen      = C'0,210,90';
color ColorRed        = C'255,70,70';
color ColorWhite      = clrWhite;
color ColorGray       = C'170,170,170';
color ColorBlack      = clrBlack;
color ColorButtonGray = C'70,70,70';
color ColorYellow     = C'255,190,0';
color ColorBlue       = C'30,120,255';

//+------------------------------------------------------------------+
//| UTILS                                                            |
//+------------------------------------------------------------------+
int DigitsBySymbol(string symbol)
{
   return (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
}

double NormalizePriceBySymbol(string symbol, double price)
{
   return NormalizeDouble(price, DigitsBySymbol(symbol));
}

double NormalizeLot(string symbol, double lot)
{
   double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);

   if(stepLot <= 0.0)
      stepLot = 0.01;

   if(lot < minLot)
      lot = minLot;

   if(lot > maxLot)
      lot = maxLot;

   lot = MathFloor(lot / stepLot) * stepLot;

   int lotDigits = 2;

   if(stepLot == 0.1)
      lotDigits = 1;
   else if(stepLot == 0.01)
      lotDigits = 2;
   else if(stepLot == 0.001)
      lotDigits = 3;
   else if(stepLot == 0.0001)
      lotDigits = 4;

   return NormalizeDouble(lot, lotDigits);
}

ENUM_ORDER_TYPE_FILLING GetFillingMode(string symbol)
{
   long filling = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);

   if((filling & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;

   if((filling & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;

   return ORDER_FILLING_RETURN;
}

bool TradingAllowed()
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
   {
      Print("Trading nao permitido no terminal.");
      return false;
   }

   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      Print("Trading nao permitido no EA.");
      return false;
   }

   long tradeMode = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE);

   if(tradeMode == SYMBOL_TRADE_MODE_DISABLED)
   {
      Print("Trading desativado para este simbolo: ", _Symbol);
      return false;
   }

   return true;
}

bool PositionAllowedByFilter()
{
   string sym = PositionGetString(POSITION_SYMBOL);
   long magic = PositionGetInteger(POSITION_MAGIC);

   if(OnlyCurrentSymbol && sym != _Symbol)
      return false;

   if(!UseMagicFilter)
      return true;

   if(magic == MagicNumber)
      return true;

   if(IncludeManualPositions && magic == 0)
      return true;

   return false;
}

bool DealAllowedByFilter(ulong dealTicket)
{
   string sym = HistoryDealGetString(dealTicket, DEAL_SYMBOL);
   long magic = HistoryDealGetInteger(dealTicket, DEAL_MAGIC);

   if(OnlyCurrentSymbol && sym != _Symbol)
      return false;

   if(!UseMagicFilter)
      return true;

   if(magic == MagicNumber)
      return true;

   if(IncludeManualPositions && magic == 0)
      return true;

   return false;
}

double GetTotalPL()
{
   double total = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      double profit = PositionGetDouble(POSITION_PROFIT);
      double swap   = PositionGetDouble(POSITION_SWAP);

      total += profit + swap;
   }

   return total;
}

int CountFilteredPositions()
{
   int count = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      count++;
   }

   return count;
}

double GetTotalOpenLoss()
{
   double totalLoss = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      double profit = PositionGetDouble(POSITION_PROFIT);
      double swap   = PositionGetDouble(POSITION_SWAP);
      double realPL = profit + swap;

      if(realPL < 0.0)
         totalLoss += realPL;
   }

   return totalLoss;
}

double GetMaxAllowedLossMoney()
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);

   if(balance <= 0.0)
      return 0.0;

   return balance * MaxLossPercent / 100.0;
}

bool IsMaxLossReached()
{
   if(!EnableMaxLossControl)
      return false;

   double maxLossMoney = GetMaxAllowedLossMoney();

   if(maxLossMoney <= 0.0)
      return false;

   double currentLoss = GetTotalOpenLoss();

   if(currentLoss <= -maxLossMoney)
      return true;

   return false;
}

datetime GetTodayStart()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   dt.hour = 0;
   dt.min  = 0;
   dt.sec  = 0;

   return StructToTime(dt);
}

double GetTodayClosedProfit()
{
   double total = 0.0;

   datetime from = GetTodayStart();
   datetime to   = TimeCurrent();

   if(!HistorySelect(from, to))
      return 0.0;

   int deals = HistoryDealsTotal();

   for(int i = 0; i < deals; i++)
   {
      ulong dealTicket = HistoryDealGetTicket(i);

      if(dealTicket == 0)
         continue;

      if(!DealAllowedByFilter(dealTicket))
         continue;

      long entry = HistoryDealGetInteger(dealTicket, DEAL_ENTRY);

      if(entry != DEAL_ENTRY_OUT &&
         entry != DEAL_ENTRY_INOUT &&
         entry != DEAL_ENTRY_OUT_BY)
         continue;

      double profit     = HistoryDealGetDouble(dealTicket, DEAL_PROFIT);
      double swap       = HistoryDealGetDouble(dealTicket, DEAL_SWAP);
      double commission = HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);
      double fee        = HistoryDealGetDouble(dealTicket, DEAL_FEE);

      total += profit + swap + commission + fee;
   }

   return total;
}

string NextBarTime()
{
   ENUM_TIMEFRAMES tf = SignalTF;

   if(tf == PERIOD_CURRENT)
      tf = (ENUM_TIMEFRAMES)_Period;

   datetime currentBar = iTime(_Symbol, tf, 0);
   int sec = PeriodSeconds(tf);

   if(sec <= 0 || currentBar <= 0)
      return "--:--";

   datetime nextBar = currentBar + sec;
   int remaining = (int)(nextBar - TimeCurrent());

   if(remaining < 0)
      remaining = 0;

   int m = remaining / 60;
   int s = remaining % 60;

   return StringFormat("%02d:%02d", m, s);
}

//+------------------------------------------------------------------+
//| DOCKING                                                          |
//+------------------------------------------------------------------+
void GetDockedPanelPosition(int &x, int &y)
{
   int chartWidth  = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0);
   int chartHeight = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);

   int w = PanelWidth;
   int h = PanelHeight;

   if(PanelDockMode == DOCK_BELOW_NATIVE_BUTTONS)
   {
      x = PanelMarginX;
      y = 115;
   }
   else if(PanelDockMode == DOCK_TOP_LEFT)
   {
      x = PanelMarginX;
      y = PanelMarginY;
   }
   else if(PanelDockMode == DOCK_TOP_RIGHT)
   {
      x = chartWidth - w - PanelMarginX;
      y = PanelMarginY;
   }
   else if(PanelDockMode == DOCK_BOTTOM_LEFT)
   {
      x = PanelMarginX;
      y = chartHeight - h - PanelMarginY;
   }
   else if(PanelDockMode == DOCK_BOTTOM_RIGHT)
   {
      x = chartWidth - w - PanelMarginX;
      y = chartHeight - h - PanelMarginY;
   }
   else
   {
      x = PanelX;
      y = PanelY;
   }

   if(x < 0)
      x = 0;

   if(y < 0)
      y = 0;
}

//+------------------------------------------------------------------+
//| OBJECTS                                                          |
//+------------------------------------------------------------------+
void CreateRect(string name, int x, int y, int w, int h, color bg, color border)
{
   string objName = P + name;

   if(ObjectFind(0, objName) < 0)
      ObjectCreate(0, objName, OBJ_RECTANGLE_LABEL, 0, 0, 0);

   ObjectSetInteger(0, objName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, objName, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, objName, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, objName, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, objName, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, objName, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, objName, OBJPROP_COLOR, border);
   ObjectSetInteger(0, objName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, objName, OBJPROP_BACK, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, objName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, objName, OBJPROP_ZORDER, 10);
}

void CreateLabel(string name, string text, int x, int y, int fontSize, color txtColor)
{
   string objName = P + name;

   if(ObjectFind(0, objName) < 0)
      ObjectCreate(0, objName, OBJ_LABEL, 0, 0, 0);

   ObjectSetInteger(0, objName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, objName, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, objName, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, objName, OBJPROP_FONTSIZE, fontSize);
   ObjectSetString(0, objName, OBJPROP_FONT, "Arial Bold");
   ObjectSetString(0, objName, OBJPROP_TEXT, text);
   ObjectSetInteger(0, objName, OBJPROP_COLOR, txtColor);
   ObjectSetInteger(0, objName, OBJPROP_BACK, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, objName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, objName, OBJPROP_ZORDER, 20);
}

void SetLabel(string name, string text, color txtColor = clrNONE)
{
   string objName = P + name;

   if(ObjectFind(0, objName) >= 0)
   {
      ObjectSetString(0, objName, OBJPROP_TEXT, text);

      if(txtColor != clrNONE)
         ObjectSetInteger(0, objName, OBJPROP_COLOR, txtColor);
   }
}

void CreateButton(string name, string text, int x, int y, int w, int h, color bg, color txtColor)
{
   string objName = P + name;

   if(ObjectFind(0, objName) < 0)
      ObjectCreate(0, objName, OBJ_BUTTON, 0, 0, 0);

   ObjectSetInteger(0, objName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, objName, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, objName, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, objName, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, objName, OBJPROP_YSIZE, h);
   ObjectSetString(0, objName, OBJPROP_TEXT, text);
   ObjectSetString(0, objName, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, objName, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, objName, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, objName, OBJPROP_COLOR, txtColor);
   ObjectSetInteger(0, objName, OBJPROP_BORDER_COLOR, ColorWhite);
   ObjectSetInteger(0, objName, OBJPROP_BACK, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, objName, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, objName, OBJPROP_HIDDEN, false);
   ObjectSetInteger(0, objName, OBJPROP_STATE, false);
   ObjectSetInteger(0, objName, OBJPROP_ZORDER, 1000);
}

//+------------------------------------------------------------------+
//| PANEL                                                            |
//+------------------------------------------------------------------+
void CreatePanel()
{
   int x;
   int y;

   GetDockedPanelPosition(x, y);

   int w = PanelWidth;

   CreateRect("MAIN", x, y, w, PanelHeight, ColorPanel, ColorBorder);

   CreateLabel("TITLE", PanelTitle, x + 16, y + 10, 12, ColorGold);

   CreateRect("BOX_MARKET", x + 10, y + 38, w - 20, 72, ColorBox, ColorBorder);
   CreateLabel("M1", "MARKET", x + 18, y + 48, 9, ColorGold);
   CreateLabel("SYMBOL", "Symbol: --", x + 28, y + 66, 8, ColorWhite);
   CreateLabel("PRICE", "Price: --", x + 28, y + 82, 8, ColorWhite);
   CreateLabel("NEXT", "Next: --", x + 28, y + 98, 8, ColorGray);

   CreateRect("BOX_SIGNAL", x + 10, y + 118, w - 20, 118, ColorBox, ColorBorder);
   CreateLabel("S1", "SIGNAL", x + 18, y + 128, 9, ColorGold);
   CreateLabel("SIGNAL", "Signal: --", x + 28, y + 146, 8, ColorWhite);
   CreateLabel("ENTRY", "Entry: --", x + 28, y + 164, 8, ColorWhite);
   CreateLabel("TP", "TP: --", x + 28, y + 182, 8, ColorGreen);
   CreateLabel("SL", "SL: --", x + 28, y + 200, 8, ColorRed);
   CreateLabel("TREND", "Trend: --", x + 28, y + 218, 8, ColorGray);

   CreateRect("BOX_PL", x + 10, y + 244, w - 20, 95, ColorBox, ColorBorder);
   CreateLabel("P1", "P/L", x + 18, y + 254, 9, ColorGold);
   CreateLabel("PL", "Open: 0.00 USD | Pos: 0", x + 18, y + 274, 9, ColorWhite);
   CreateLabel("DAILY_PL", "Daily: 0.00 USD", x + 18, y + 292, 9, ColorWhite);
   CreateLabel("TOTAL_DAY", "Today Total: 0.00 USD", x + 18, y + 310, 8, ColorGray);
   CreateLabel("LOSS_INFO", "Loss: 0.00 / -0.00", x + 18, y + 326, 8, ColorGray);

   int bx = x + 10;
   int by = y + 350;
   int bw = (w - 26) / 2;
   int gap = 6;

   CreateButton("BTN_BUY", "BUY", bx, by, bw, 26, ColorGreen, ColorWhite);
   CreateButton("BTN_SELL", "SELL", bx + bw + gap, by, bw, 26, ColorRed, ColorWhite);

   CreateButton("BTN_BE_ALL", "BE All", bx, by + 32, w - 20, 24, ColorBlue, ColorWhite);

   CreateButton("BTN_BE_BUY", "BE BUY", bx, by + 62, bw, 24, ColorGreen, ColorWhite);
   CreateButton("BTN_BE_SELL", "BE SELL", bx + bw + gap, by + 62, bw, 24, ColorRed, ColorWhite);

   CreateButton("BTN_CLOSE_ALL", "Close All", bx, by + 92, bw, 24, ColorRed, ColorWhite);
   CreateButton("BTN_CLOSE_50", "Close 50%", bx + bw + gap, by + 92, bw, 24, ColorButtonGray, ColorWhite);

   CreateButton("BTN_PROFIT", "Take Profit", bx, by + 122, bw, 24, ColorGreen, ColorWhite);
   CreateButton("BTN_LOSS", "Close Loss", bx + bw + gap, by + 122, bw, 24, ColorRed, ColorWhite);

   CreateButton("BTN_PAUSE", "Pause EA", bx, by + 152, w - 20, 24, ColorYellow, ColorBlack);
   CreateButton("BTN_DISABLE_TP", "Disable TP", bx, by + 182, w - 20, 24, ColorRed, ColorWhite);
   CreateButton("BTN_UNLOCK", "UNLOCK LOSS", bx, by + 212, w - 20, 24, ColorBlue, ColorWhite);

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| SIGNAL                                                           |
//+------------------------------------------------------------------+
string GetSignal(double &entry, double &tp, double &sl, color &sigColor)
{
   entry = 0.0;
   tp    = 0.0;
   sl    = 0.0;

   if(emaFastHandle == INVALID_HANDLE || emaSlowHandle == INVALID_HANDLE || rsiHandle == INVALID_HANDLE)
   {
      sigColor = ColorGray;
      return "NO DATA";
   }

   double fast[];
   double slow[];
   double rsi[];

   ArrayResize(fast, 3);
   ArrayResize(slow, 3);
   ArrayResize(rsi, 3);

   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   ArraySetAsSeries(rsi, true);

   if(CopyBuffer(emaFastHandle, 0, 0, 3, fast) <= 0)
   {
      sigColor = ColorGray;
      return "NO DATA";
   }

   if(CopyBuffer(emaSlowHandle, 0, 0, 3, slow) <= 0)
   {
      sigColor = ColorGray;
      return "NO DATA";
   }

   if(CopyBuffer(rsiHandle, 0, 0, 3, rsi) <= 0)
   {
      sigColor = ColorGray;
      return "NO DATA";
   }

   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   bool buySignal  = fast[0] > slow[0] && rsi[0] > 50.0;
   bool sellSignal = fast[0] < slow[0] && rsi[0] < 50.0;

   if(buySignal)
   {
      entry = NormalizePriceBySymbol(_Symbol, ask);
      tp    = NormalizePriceBySymbol(_Symbol, entry + DefaultTP_Points * point);
      sl    = NormalizePriceBySymbol(_Symbol, entry - DefaultSL_Points * point);

      sigColor = ColorGreen;
      return "BUY";
   }

   if(sellSignal)
   {
      entry = NormalizePriceBySymbol(_Symbol, bid);
      tp    = NormalizePriceBySymbol(_Symbol, entry - DefaultTP_Points * point);
      sl    = NormalizePriceBySymbol(_Symbol, entry + DefaultSL_Points * point);

      sigColor = ColorRed;
      return "SELL";
   }

   sigColor = ColorGold;
   return "WAIT";
}

//+------------------------------------------------------------------+
//| UPDATE PANEL                                                     |
//+------------------------------------------------------------------+
void UpdatePanel()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   SetLabel("SYMBOL", "Symbol: " + _Symbol);
   SetLabel("PRICE", "Price: " + DoubleToString(bid, DigitsBySymbol(_Symbol)));
   SetLabel("NEXT", "Next: " + NextBarTime());

   double entry;
   double tp;
   double sl;
   color sigColor;

   string sig = GetSignal(entry, tp, sl, sigColor);

   SetLabel("SIGNAL", "Signal: " + sig, sigColor);

   if(entry > 0)
      SetLabel("ENTRY", "Entry: " + DoubleToString(entry, DigitsBySymbol(_Symbol)), ColorWhite);
   else
      SetLabel("ENTRY", "Entry: --", ColorWhite);

   if(tp > 0)
      SetLabel("TP", "TP: " + DoubleToString(tp, DigitsBySymbol(_Symbol)), ColorGreen);
   else
      SetLabel("TP", "TP: --", ColorGreen);

   if(sl > 0)
      SetLabel("SL", "SL: " + DoubleToString(sl, DigitsBySymbol(_Symbol)), ColorRed);
   else
      SetLabel("SL", "SL: --", ColorRed);

   string trend = "DISABLED";
   color trendColor = ColorGray;

   if(!EA_Paused)
   {
      if(sig == "BUY")
      {
         trend = "BULLISH";
         trendColor = ColorGreen;
      }
      else if(sig == "SELL")
      {
         trend = "BEARISH";
         trendColor = ColorRed;
      }
      else
      {
         trend = "SIDEWAYS";
         trendColor = ColorGold;
      }
   }

   SetLabel("TREND", "Trend: " + trend, trendColor);

   double openPL       = GetTotalPL();
   int posCount        = CountFilteredPositions();
   double openLoss     = GetTotalOpenLoss();
   double maxLossMoney = GetMaxAllowedLossMoney();
   double dailyClosed  = GetTodayClosedProfit();
   double todayTotal   = dailyClosed + openPL;

   color openColor = ColorWhite;
   if(openPL > 0.0)
      openColor = ColorGreen;
   else if(openPL < 0.0)
      openColor = ColorRed;

   color dailyColor = ColorWhite;
   if(dailyClosed > 0.0)
      dailyColor = ColorGreen;
   else if(dailyClosed < 0.0)
      dailyColor = ColorRed;

   color totalDayColor = ColorWhite;
   if(todayTotal > 0.0)
      totalDayColor = ColorGreen;
   else if(todayTotal < 0.0)
      totalDayColor = ColorRed;

   SetLabel("PL",
            "Open: " + DoubleToString(openPL, 2) + " USD | Pos: " + IntegerToString(posCount),
            openColor);

   SetLabel("DAILY_PL",
            "Daily: " + DoubleToString(dailyClosed, 2) + " USD",
            dailyColor);

   SetLabel("TOTAL_DAY",
            "Today Total: " + DoubleToString(todayTotal, 2) + " USD",
            totalDayColor);

   if(EnableMaxLossControl)
   {
      color lossColor = ColorGray;

      if(openLoss < 0.0)
         lossColor = ColorRed;

      if(MaxLossTriggered)
         lossColor = ColorRed;

      string lockText = "";

      if(MaxLossTriggered)
         lockText = " | LOCK";

      SetLabel("LOSS_INFO",
               "Loss: " + DoubleToString(openLoss, 2) +
               " / -" + DoubleToString(maxLossMoney, 2) + lockText,
               lossColor);
   }
   else
   {
      SetLabel("LOSS_INFO", "Loss control: OFF", ColorGray);
   }

   if(ObjectFind(0, P + "BTN_PAUSE") >= 0)
   {
      ObjectSetString(0, P + "BTN_PAUSE", OBJPROP_TEXT, EA_Paused ? "Resume EA" : "Pause EA");
      ObjectSetInteger(0, P + "BTN_PAUSE", OBJPROP_BGCOLOR, EA_Paused ? ColorGreen : ColorYellow);
      ObjectSetInteger(0, P + "BTN_PAUSE", OBJPROP_COLOR, EA_Paused ? ColorWhite : ColorBlack);
      ObjectSetInteger(0, P + "BTN_PAUSE", OBJPROP_STATE, false);
   }

   if(ObjectFind(0, P + "BTN_DISABLE_TP") >= 0)
   {
      ObjectSetString(0, P + "BTN_DISABLE_TP", OBJPROP_TEXT, TP_Disabled ? "Enable TP" : "Disable TP");
      ObjectSetInteger(0, P + "BTN_DISABLE_TP", OBJPROP_BGCOLOR, TP_Disabled ? ColorGreen : ColorRed);
      ObjectSetInteger(0, P + "BTN_DISABLE_TP", OBJPROP_STATE, false);
   }

   if(ObjectFind(0, P + "BTN_UNLOCK") >= 0)
   {
      ObjectSetString(0, P + "BTN_UNLOCK", OBJPROP_TEXT, MaxLossTriggered ? "UNLOCK LOSS" : "LOSS OK");
      ObjectSetInteger(0, P + "BTN_UNLOCK", OBJPROP_BGCOLOR, MaxLossTriggered ? ColorBlue : ColorButtonGray);
      ObjectSetInteger(0, P + "BTN_UNLOCK", OBJPROP_COLOR, ColorWhite);
      ObjectSetInteger(0, P + "BTN_UNLOCK", OBJPROP_STATE, false);
   }

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| MAX LOSS CONTROL                                                 |
//+------------------------------------------------------------------+
void CheckMaxLossControl()
{
   if(!EnableMaxLossControl)
      return;

   if(MaxLossTriggered)
      return;

   if(IsMaxLossReached())
   {
      MaxLossTriggered = true;

      double currentLoss = GetTotalOpenLoss();
      double maxLossMoney = GetMaxAllowedLossMoney();

      Print("LIMITE DE PERDA ATINGIDO em ", _Symbol,
            " | Perda atual=", DoubleToString(currentLoss, 2),
            " | Limite=", DoubleToString(-maxLossMoney, 2),
            " | Percentual=", DoubleToString(MaxLossPercent, 2), "%");

      if(CloseAllWhenMaxLossHit)
      {
         Print("Fechando todas as posicoes por limite de perda. Simbolo=", _Symbol);
         CloseAllPositions();
      }
   }
}

bool CanOpenNewOrderByLossControl()
{
   if(!EnableMaxLossControl)
      return true;

   CheckMaxLossControl();

   if(MaxLossTriggered && BlockNewOrdersAfterLoss)
   {
      Print("Nova entrada bloqueada por limite de perda maxima. Simbolo=", _Symbol);
      return false;
   }

   return true;
}

void UnlockMaxLoss()
{
   MaxLossTriggered = false;

   Print("Max Loss desbloqueado manualmente em ", _Symbol,
         " | Novas entradas permitidas novamente.");

   UpdatePanel();
}

//+------------------------------------------------------------------+
//| OPEN ORDER ROBUSTO                                               |
//+------------------------------------------------------------------+
bool SendMarketOrder(string sym, ENUM_ORDER_TYPE orderType, double lot)
{
   MqlTradeRequest request;
   MqlTradeResult  result;

   ZeroMemory(request);
   ZeroMemory(result);

   double price = 0.0;

   if(orderType == ORDER_TYPE_BUY)
      price = SymbolInfoDouble(sym, SYMBOL_ASK);
   else
      price = SymbolInfoDouble(sym, SYMBOL_BID);

   request.action       = TRADE_ACTION_DEAL;
   request.symbol       = sym;
   request.volume       = lot;
   request.type         = orderType;
   request.price        = price;
   request.deviation    = SlippagePoints;
   request.magic        = MagicNumber;
   request.type_time    = ORDER_TIME_GTC;
   request.type_filling = GetFillingMode(sym);
   request.comment      = "Panel Open " + sym;

   bool sent = OrderSend(request, result);

   if(!sent)
   {
      Print("OrderSend falhou em ", sym,
            " erro=", GetLastError(),
            " retcode=", result.retcode,
            " comment=", result.comment);
      return false;
   }

   if(result.retcode == TRADE_RETCODE_DONE ||
      result.retcode == TRADE_RETCODE_DONE_PARTIAL ||
      result.retcode == TRADE_RETCODE_PLACED)
   {
      Print("Ordem enviada em ", sym,
            " retcode=", result.retcode,
            " deal=", result.deal,
            " order=", result.order);
      return true;
   }

   Print("Ordem recusada em ", sym,
         " retcode=", result.retcode,
         " comment=", result.comment);

   return false;
}

bool ModifyLastPositionSLTP(string sym, long posType, double sl, double tp)
{
   Sleep(300);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(PositionGetString(POSITION_SYMBOL) != sym)
         continue;

      long type = PositionGetInteger(POSITION_TYPE);

      if(type != posType)
         continue;

      trade.SetExpertMagicNumber(MagicNumber);
      trade.SetDeviationInPoints(SlippagePoints);

      bool modified = trade.PositionModify(ticket, sl, tp);

      if(!modified)
      {
         Print("Erro ao colocar SL/TP em ", sym,
               " ticket=", ticket,
               " retcode=", trade.ResultRetcode(),
               " desc=", trade.ResultRetcodeDescription());
         return false;
      }

      Print("SL/TP aplicado em ", sym,
            " ticket=", ticket,
            " SL=", sl,
            " TP=", tp);

      return true;
   }

   Print("Nao encontrou posicao para modificar SL/TP em ", sym);
   return false;
}

bool OpenBuy()
{
   if(EA_Paused)
   {
      Print("EA pausado. BUY cancelado em ", _Symbol);
      return false;
   }

   if(!TradingAllowed())
      return false;

   if(!CanOpenNewOrderByLossControl())
      return false;

   string sym = _Symbol;

   double lot   = NormalizeLot(sym, TradeLot);
   double ask   = SymbolInfoDouble(sym, SYMBOL_ASK);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);

   double sl = NormalizePriceBySymbol(sym, ask - DefaultSL_Points * point);
   double tp = NormalizePriceBySymbol(sym, ask + DefaultTP_Points * point);

   if(TP_Disabled)
      tp = 0.0;

   bool opened = SendMarketOrder(sym, ORDER_TYPE_BUY, lot);

   if(!opened)
      return false;

   ModifyLastPositionSLTP(sym, POSITION_TYPE_BUY, sl, tp);

   return true;
}

bool OpenSell()
{
   if(EA_Paused)
   {
      Print("EA pausado. SELL cancelado em ", _Symbol);
      return false;
   }

   if(!TradingAllowed())
      return false;

   if(!CanOpenNewOrderByLossControl())
      return false;

   string sym = _Symbol;

   double lot   = NormalizeLot(sym, TradeLot);
   double bid   = SymbolInfoDouble(sym, SYMBOL_BID);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);

   double sl = NormalizePriceBySymbol(sym, bid + DefaultSL_Points * point);
   double tp = NormalizePriceBySymbol(sym, bid - DefaultTP_Points * point);

   if(TP_Disabled)
      tp = 0.0;

   bool opened = SendMarketOrder(sym, ORDER_TYPE_SELL, lot);

   if(!opened)
      return false;

   ModifyLastPositionSLTP(sym, POSITION_TYPE_SELL, sl, tp);

   return true;
}

//+------------------------------------------------------------------+
//| BREAK EVEN                                                       |
//+------------------------------------------------------------------+
void MovePositionsToBreakEven(int mode)
{
   if(!TradingAllowed())
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      string sym       = PositionGetString(POSITION_SYMBOL);
      long type        = PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double profit    = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      if(mode == 1 && type != POSITION_TYPE_BUY)
         continue;

      if(mode == 2 && type != POSITION_TYPE_SELL)
         continue;

      if(BreakEvenOnlyProfit && profit <= 0.0)
         continue;

      double bid = SymbolInfoDouble(sym, SYMBOL_BID);
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK);

      int stopsLevel = (int)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL);
      double symbolPoint = SymbolInfoDouble(sym, SYMBOL_POINT);
      double minDistance = stopsLevel * symbolPoint;

      int symDigits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);

      double newSL = 0.0;

      if(type == POSITION_TYPE_BUY)
      {
         newSL = openPrice + BreakEvenOffsetPoints * symbolPoint;
         newSL = NormalizeDouble(newSL, symDigits);

         if(newSL >= bid - minDistance)
            continue;

         if(currentSL > 0.0 && currentSL >= newSL)
            continue;
      }
      else if(type == POSITION_TYPE_SELL)
      {
         newSL = openPrice - BreakEvenOffsetPoints * symbolPoint;
         newSL = NormalizeDouble(newSL, symDigits);

         if(newSL <= ask + minDistance)
            continue;

         if(currentSL > 0.0 && currentSL <= newSL)
            continue;
      }
      else
      {
         continue;
      }

      trade.PositionModify(ticket, newSL, currentTP);
   }
}

//+------------------------------------------------------------------+
//| CLOSE                                                            |
//+------------------------------------------------------------------+
bool ClosePositionVolume(ulong ticket, double volumeToClose = 0.0)
{
   if(!PositionSelectByTicket(ticket))
      return false;

   string sym    = PositionGetString(POSITION_SYMBOL);
   long type     = PositionGetInteger(POSITION_TYPE);
   double volume = PositionGetDouble(POSITION_VOLUME);

   if(volume <= 0.0)
      return false;

   if(volumeToClose <= 0.0 || volumeToClose > volume)
      volumeToClose = volume;

   volumeToClose = NormalizeLot(sym, volumeToClose);

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   bool closed = false;

   if(volumeToClose >= volume)
      closed = trade.PositionClose(ticket);
   else
      closed = trade.PositionClosePartial(ticket, volumeToClose);

   if(closed)
      return true;

   MqlTradeRequest request;
   MqlTradeResult  result;

   ZeroMemory(request);
   ZeroMemory(result);

   request.action       = TRADE_ACTION_DEAL;
   request.symbol       = sym;
   request.position     = ticket;
   request.volume       = volumeToClose;
   request.magic        = MagicNumber;
   request.deviation    = SlippagePoints;
   request.type_time    = ORDER_TIME_GTC;
   request.type_filling = GetFillingMode(sym);
   request.comment      = "Panel Close " + sym;

   if(type == POSITION_TYPE_BUY)
   {
      request.type  = ORDER_TYPE_SELL;
      request.price = SymbolInfoDouble(sym, SYMBOL_BID);
   }
   else if(type == POSITION_TYPE_SELL)
   {
      request.type  = ORDER_TYPE_BUY;
      request.price = SymbolInfoDouble(sym, SYMBOL_ASK);
   }
   else
   {
      return false;
   }

   bool sent = OrderSend(request, result);

   if(!sent)
   {
      Print("Erro Close OrderSend ticket=", ticket,
            " erro=", GetLastError(),
            " retcode=", result.retcode,
            " comment=", result.comment);
      return false;
   }

   if(result.retcode == TRADE_RETCODE_DONE ||
      result.retcode == TRADE_RETCODE_DONE_PARTIAL ||
      result.retcode == TRADE_RETCODE_PLACED)
      return true;

   Print("Close recusado ticket=", ticket,
         " retcode=", result.retcode,
         " comment=", result.comment);

   return false;
}

void CloseAllPositions()
{
   if(!TradingAllowed())
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      ClosePositionVolume(ticket, 0.0);
   }
}

void CloseProfitPositions()
{
   if(!TradingAllowed())
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      double profit = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      if(profit > 0.0)
         ClosePositionVolume(ticket, 0.0);
   }
}

void CloseLossPositions()
{
   if(!TradingAllowed())
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      double profit = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      if(profit < 0.0)
         ClosePositionVolume(ticket, 0.0);
   }
}

void ClosePartialPositions(double percent)
{
   if(!TradingAllowed())
      return;

   if(percent <= 0.0 || percent > 100.0)
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      string sym = PositionGetString(POSITION_SYMBOL);
      double volume = PositionGetDouble(POSITION_VOLUME);

      double lotStep = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);

      if(lotStep <= 0.0)
         lotStep = 0.01;

      double closeVol = volume * percent / 100.0;
      closeVol = MathFloor(closeVol / lotStep) * lotStep;
      closeVol = NormalizeLot(sym, closeVol);

      if(closeVol > 0.0)
         ClosePositionVolume(ticket, closeVol);
   }
}

//+------------------------------------------------------------------+
//| TP CONTROL                                                       |
//+------------------------------------------------------------------+
void DisableAllTP()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      double sl = PositionGetDouble(POSITION_SL);
      trade.PositionModify(ticket, sl, 0.0);
   }
}

void EnableSuggestedTP()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      if(!PositionAllowedByFilter())
         continue;

      string sym = PositionGetString(POSITION_SYMBOL);
      double point = SymbolInfoDouble(sym, SYMBOL_POINT);

      long type = PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);

      double tp = 0.0;

      if(type == POSITION_TYPE_BUY)
         tp = NormalizePriceBySymbol(sym, openPrice + DefaultTP_Points * point);
      else if(type == POSITION_TYPE_SELL)
         tp = NormalizePriceBySymbol(sym, openPrice - DefaultTP_Points * point);

      if(tp > 0.0)
         trade.PositionModify(ticket, sl, tp);
   }
}

//+------------------------------------------------------------------+
//| DELETE OBJECTS                                                   |
//+------------------------------------------------------------------+
void DeletePanelObjects()
{
   int total = ObjectsTotal(0, -1, -1);

   for(int i = total - 1; i >= 0; i--)
   {
      string objName = ObjectName(0, i);

      if(StringFind(objName, P) == 0)
         ObjectDelete(0, objName);
   }

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| EVENTS                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   P = "SCP_" + IntegerToString((long)ChartID()) + "_" + _Symbol + "_";

   ChartSetInteger(0, CHART_FOREGROUND, false);
   ChartSetInteger(0, CHART_EVENT_OBJECT_CREATE, true);
   ChartSetInteger(0, CHART_EVENT_OBJECT_DELETE, true);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);

   ENUM_TIMEFRAMES tf = SignalTF;

   if(tf == PERIOD_CURRENT)
      tf = (ENUM_TIMEFRAMES)_Period;

   emaFastHandle = iMA(_Symbol, tf, FastEMA, 0, MODE_EMA, PRICE_CLOSE);
   emaSlowHandle = iMA(_Symbol, tf, SlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   rsiHandle     = iRSI(_Symbol, tf, RSIPeriod, PRICE_CLOSE);

   if(emaFastHandle == INVALID_HANDLE || emaSlowHandle == INVALID_HANDLE || rsiHandle == INVALID_HANDLE)
   {
      Print("Erro ao criar indicadores para ", _Symbol);
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   DeletePanelObjects();

   CreatePanel();
   UpdatePanel();

   EventSetTimer(1);

   Print("Painel iniciado em ", _Symbol,
         " | ChartID=", ChartID(),
         " | Prefix=", P);

   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();

   if(emaFastHandle != INVALID_HANDLE)
      IndicatorRelease(emaFastHandle);

   if(emaSlowHandle != INVALID_HANDLE)
      IndicatorRelease(emaSlowHandle);

   if(rsiHandle != INVALID_HANDLE)
      IndicatorRelease(rsiHandle);

   DeletePanelObjects();
}

void OnTick()
{
   CheckMaxLossControl();
   UpdatePanel();
}

void OnTimer()
{
   ChartSetInteger(0, CHART_FOREGROUND, false);
   CheckMaxLossControl();
   UpdatePanel();
}

void OnChartEvent(const int id,
                  const long &lparam,
                  const double &dparam,
                  const string &sparam)
{
   if(id == CHARTEVENT_CHART_CHANGE)
   {
      ChartSetInteger(0, CHART_FOREGROUND, false);
      CreatePanel();
      UpdatePanel();
      return;
   }

   if(id != CHARTEVENT_OBJECT_CLICK)
      return;

   Print("CLIQUE DETECTADO EM ", _Symbol, " | Objeto: ", sparam);

   if(StringFind(sparam, P) != 0)
      return;

   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   ChartRedraw();

   string btn = sparam;
   StringReplace(btn, P, "");

   Print("Botao processado: ", btn, " | Simbolo: ", _Symbol);

   if(btn == "BTN_BUY")
      OpenBuy();
   else if(btn == "BTN_SELL")
      OpenSell();
   else if(btn == "BTN_BE_ALL")
      MovePositionsToBreakEven(0);
   else if(btn == "BTN_BE_BUY")
      MovePositionsToBreakEven(1);
   else if(btn == "BTN_BE_SELL")
      MovePositionsToBreakEven(2);
   else if(btn == "BTN_CLOSE_ALL")
      CloseAllPositions();
   else if(btn == "BTN_CLOSE_50")
      ClosePartialPositions(50.0);
   else if(btn == "BTN_PROFIT")
      CloseProfitPositions();
   else if(btn == "BTN_LOSS")
      CloseLossPositions();
   else if(btn == "BTN_PAUSE")
      EA_Paused = !EA_Paused;
   else if(btn == "BTN_DISABLE_TP")
   {
      TP_Disabled = !TP_Disabled;

      if(TP_Disabled)
         DisableAllTP();
      else
         EnableSuggestedTP();
   }
   else if(btn == "BTN_UNLOCK")
   {
      UnlockMaxLoss();
   }

   CheckMaxLossControl();
   UpdatePanel();
}
//+------------------------------------------------------------------+
