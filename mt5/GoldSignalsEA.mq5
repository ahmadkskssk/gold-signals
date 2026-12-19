//+------------------------------------------------------------------+
//| GoldSignalsEA.mq5                                                |
//| Trend-pullback strategy for gold on M1, same rules as the        |
//| gold-signals website. Test on a DEMO account first.             |
//+------------------------------------------------------------------+
#property copyright "gold-signals"
#property version   "1.00"

#include <Trade/Trade.mqh>

//--- inputs
input double InpMinTPPips      = 50;    // Minimum take profit (pips)
input double InpMaxSLPips      = 50;    // Maximum stop loss (pips)
input double InpPipSize        = 0.10;  // Pip size in price ($0.10 for most gold brokers)
input double InpLots           = 0.01;  // Fixed lot size (used when RiskPercent = 0)
input double InpRiskPercent    = 0;     // Risk % of balance per trade (0 = use fixed lots)
input double InpMaxSpreadPips  = 5;     // Skip signal if spread is wider (pips)
input int    InpMaxBarsInTrade = 120;   // Close trade after this many minutes
input int    InpMaxTradesPerDay= 20;    // Max trades per day
input bool   InpSessionFilter  = false; // Trade only London + New York (07:00-20:00 server time)
input int    InpSessionStart   = 7;     // Session start hour (server time)
input int    InpSessionEnd     = 20;    // Session end hour (server time)
input long   InpMagic          = 505050;// Magic number

CTrade trade;
int hE20, hE50, hE200, hRSI, hATR;
datetime lastBar = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   if(_Period != PERIOD_M1)
      Print("Warning: this EA is built for the M1 chart. Current timeframe: ", EnumToString((ENUM_TIMEFRAMES)_Period));

   hE20  = iMA(_Symbol, PERIOD_M1, 20,  0, MODE_EMA, PRICE_CLOSE);
   hE50  = iMA(_Symbol, PERIOD_M1, 50,  0, MODE_EMA, PRICE_CLOSE);
   hE200 = iMA(_Symbol, PERIOD_M1, 200, 0, MODE_EMA, PRICE_CLOSE);
   hRSI  = iRSI(_Symbol, PERIOD_M1, 14, PRICE_CLOSE);
   hATR  = iATR(_Symbol, PERIOD_M1, 14);
   if(hE20 == INVALID_HANDLE || hE50 == INVALID_HANDLE || hE200 == INVALID_HANDLE ||
      hRSI == INVALID_HANDLE || hATR == INVALID_HANDLE)
   {
      Print("Could not create indicators");
      return INIT_FAILED;
   }
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(30);
   trade.SetTypeFillingBySymbol(_Symbol);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   IndicatorRelease(hE20); IndicatorRelease(hE50); IndicatorRelease(hE200);
   IndicatorRelease(hRSI); IndicatorRelease(hATR);
}

//+------------------------------------------------------------------+
bool HasPosition(ulong &ticket, datetime &openTime)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
      {
         ticket = t;
         openTime = (datetime)PositionGetInteger(POSITION_TIME);
         return true;
      }
   }
   return false;
}

int TradesToday()
{
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime dayStart = StructToTime(d);
   if(!HistorySelect(dayStart, TimeCurrent() + 60)) return 0;
   int n = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong t = HistoryDealGetTicket(i);
      if(HistoryDealGetString(t, DEAL_SYMBOL) == _Symbol &&
         HistoryDealGetInteger(t, DEAL_MAGIC) == InpMagic &&
         HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN)
         n++;
   }
   return n;
}

double LotsFor(double riskPrice)
{
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double vstep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double lots = InpLots;
   if(InpRiskPercent > 0)
   {
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      if(tickSize > 0 && tickValue > 0 && riskPrice > 0)
      {
         double lossPerLot = riskPrice / tickSize * tickValue;
         lots = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0 / lossPerLot;
      }
   }
   if(vstep > 0) lots = MathFloor(lots / vstep) * vstep;
   return MathMax(vmin, MathMin(vmax, lots));
}

//+------------------------------------------------------------------+
void OnTick()
{
   // time exit for an open trade
   ulong ticket; datetime openTime;
   bool inTrade = HasPosition(ticket, openTime);
   if(inTrade && TimeCurrent() - openTime >= InpMaxBarsInTrade * 60)
   {
      trade.PositionClose(ticket);
      Print("Closed after ", InpMaxBarsInTrade, " minutes");
      return;
   }

   // run once per new M1 bar
   datetime bar = iTime(_Symbol, PERIOD_M1, 0);
   if(bar == lastBar) return;
   lastBar = bar;
   if(inTrade) return;

   if(InpSessionFilter)
   {
      MqlDateTime d; TimeToStruct(TimeCurrent(), d);
      if(d.hour < InpSessionStart || d.hour >= InpSessionEnd) return;
   }
   if(TradesToday() >= InpMaxTradesPerDay) return;

   // data: index 0 = forming bar, 1 = last closed bar
   const int N = 15;
   double e20[], e50[], e200[], rsi[], atr[];
   MqlRates r[];
   ArraySetAsSeries(e20, true); ArraySetAsSeries(e50, true); ArraySetAsSeries(e200, true);
   ArraySetAsSeries(rsi, true); ArraySetAsSeries(atr, true); ArraySetAsSeries(r, true);
   if(CopyBuffer(hE20, 0, 0, N, e20) < N || CopyBuffer(hE50, 0, 0, N, e50) < N ||
      CopyBuffer(hE200, 0, 0, N, e200) < N || CopyBuffer(hRSI, 0, 0, N, rsi) < N ||
      CopyBuffer(hATR, 0, 0, N, atr) < N || CopyRates(_Symbol, PERIOD_M1, 0, N, r) < N)
      return;

   double pip = InpPipSize;
   double tpMin = InpMinTPPips * pip, maxRisk = InpMaxSLPips * pip;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask - bid > InpMaxSpreadPips * pip) { Print("Spread too wide, skipping"); return; }

   for(int side = 0; side < 2; side++)
   {
      bool B = (side == 0);
      double s = B ? 1 : -1;

      bool trend = s * (e50[1] - e200[1]) > 0 && s * (e50[1] - e50[6]) > 0 && s * (r[1].close - e50[1]) > 0;

      bool touched = false;
      for(int j = 1; j <= 6; j++)
         if(B ? r[j].low <= e20[j] : r[j].high >= e20[j]) touched = true;

      bool rsiCross = false;
      for(int j = 1; j <= 3; j++)
         if(B ? (rsi[j] > 50 && rsi[j + 1] <= 50) : (rsi[j] < 50 && rsi[j + 1] >= 50)) rsiCross = true;

      bool confirm = B ? (r[1].close > r[1].open && r[1].close > r[2].high)
                       : (r[1].close < r[1].open && r[1].close < r[2].low);

      bool volOk = atr[1] * 6 >= tpMin;

      double sw = B ? r[1].low : r[1].high;
      for(int j = 1; j <= 10; j++) sw = B ? MathMin(sw, r[j].low) : MathMax(sw, r[j].high);
      double sl = sw - s * 0.3 * atr[1];
      double entry = B ? ask : bid;
      double risk = MathAbs(entry - sl);
      bool riskOk = risk <= maxRisk && risk >= 0.5 * atr[1] && s * (entry - sl) > 0;

      if(!(trend && touched && rsiCross && confirm && volOk && riskOk)) continue;

      double tpDist = MathMax(tpMin, 1.5 * risk);
      double tp = entry + s * tpDist;
      sl = NormalizeDouble(sl, _Digits);
      tp = NormalizeDouble(tp, _Digits);
      double lots = LotsFor(risk);

      bool ok = B ? trade.Buy(lots, _Symbol, 0, sl, tp, "gold-signals BUY")
                  : trade.Sell(lots, _Symbol, 0, sl, tp, "gold-signals SELL");
      PrintFormat("%s %.2f lots  entry %.2f  SL %.2f (-%.0f pips)  TP %.2f (+%.0f pips)  result=%s %s",
                  B ? "BUY" : "SELL", lots, entry, sl, risk / pip, tp, tpDist / pip,
                  ok ? "sent" : "FAILED", trade.ResultRetcodeDescription());
      return;
   }
}
//+------------------------------------------------------------------+
