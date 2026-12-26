//+------------------------------------------------------------------+
//|                                    RoverGray_Zee_007_VWAP.mq5    |
//|  MT5 EA: AVWAP, Swing H/L, OB Retest/Breakout, Toggle FVG, HUD   |
//+------------------------------------------------------------------+
#property copyright "Ported for MetaTrader 5"
#property version   "1.80"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_OB_SIGNAL_MODE
{
   OB_SIG_RETEST_ONLY          = 0, // Confirmed OB Retest Only
   OB_SIG_BREAKOUT_ONLY        = 1, // Confirmed OB Breakout Only
   OB_SIG_RETEST_OR_BREAKOUT   = 2  // Confirmed OB Retest or Breakout
};

//--- Timeframe & Anchored VWAP Inputs
input ENUM_TIMEFRAMES    InpDefaultTimeframe    = PERIOD_M1;        // Default Timeframe (1M)
input bool               InpStrictM1Only        = false;            // Block Execution If Chart != M1
input bool               InpUseAnchoredVWAP     = true;             // Use Anchored VWAP Strategy Filter
input bool               InpShowAnchoredVWAP    = true;             // Draw Anchored VWAP on Chart
input color              InpAVWAPColor          = clrGold;          // Anchored VWAP Line Color
input int                InpAVWAPWidth          = 2;                // Anchored VWAP Line Width
input ENUM_OB_SIGNAL_MODE InpSignalMode         = OB_SIG_RETEST_OR_BREAKOUT; // OB Signal Trigger

//--- Swing / Chart Overlay Inputs
input int                InpSwingLength         = 50;               // Swing Length (lower if testing sparse history)
input bool               InpLevels              = true;             // Show Swing Levels
input bool               InpBrokenLevels        = false;            // Style Broken Levels
input bool               InpHistoryLevels       = false;            // Keep History Levels
input bool               InpShadow              = true;             // Show Level Shadow
input int                InpShadowWidth         = 6;                // Shadow Line Width
input color              InpUpperColor          = clrBlack;         // Upper Swing Color (▽)
input color              InpLowerColor          = clrBlack;         // Lower Swing Color (△)
input string             InpPrefix              = "GH_BOT_";        // Chart Object Prefix
input int                InpMaxBarsScan         = 3000;             // Max Bars to Seed on Init

//--- Smart Money Concepts (OB, FVG, Strong/Weak) Inputs
input bool               InpShowStrongWeak      = true;             // Show Strong/Weak High & Low
input bool               InpShowOB              = true;             // Show Order Blocks
input int                InpMaxOB               = 5;                // Max Order Blocks Displayed
input int                InpOBLookback          = 12;               // OB Impulse Lookback Bars
input color              InpBullOBColor         = clrLimeGreen;     // Bullish OB Color
input color              InpBearOBColor         = clrLightCoral;    // Bearish OB Color (Light Red)

input bool               InpUseFVG              = true;             // Enable FVG Logic / Confluence
input bool               InpShowFVG             = true;             // Show Fair Value Gaps (when Enabled)
input bool               InpRequireFVGConfluence= false;            // Require FVG Alignment for OB Signals
input int                InpMaxFVG              = 10;               // Max FVGs Displayed
input int                InpFVGExtendBars       = 8;                // FVG Right Extension (Bars)
input color              InpBullFVGColor        = clrLightBlue;     // Bullish FVG Color
input color              InpBearFVGColor        = C'216,180,248';   // Bearish FVG Color (Light Purple)

//--- Anti-Whipsaw / Opposite Signal Protection
input bool               InpLockOppositeOnTrendTrade = true;        // Don't Flip Opposite While Trend Trade Active
input int                InpOppositeCooldownBars  = 15;               // Min Bars Before Opposite Signal (0=Off)

//--- MTF HUD Inputs (Bottom-Left Unshaded, White-Chart Contrast)
input bool               InpShowMTFHUD          = true;             // Show Bias & Market Structure HUD
input int                InpHudX                = 16;               // HUD Left X Distance
input int                InpHudY                = 24;               // HUD Bottom Y Distance

//--- Bot / Execution & Trade Visuals Inputs
input ulong              InpMagicNumber         = 20261218;         // Magic Number
input double             InpLotSize             = 0.01;             // Trade Amount (Lot Size)
input int                InpMaxConcurrentTrades = 1;                // Concurrent Trades (Default = 1)
input bool               InpEnterOnRetest       = true;             // Enter on Retest (true/false)
input int                InpMaxTotalTrades      = 1;                // Maximum Number of Trades (Default = 1)
input int                InpSlippagePts         = 20;               // Max Slippage (Points)
input double             InpStopLossPips        = 0.0;              // Fixed Stop Loss (Pips, 0 = use OB boundary)
input double             InpTakeProfitPips      = 0.0;              // Fixed Take Profit (Pips, 0 = use RR TPs)
input double             InpSLBufferPips        = 2.0;              // Extra SL Buffer Beyond OB (Pips)
input double             InpTP1_RR              = 1.5;              // TP1 Risk:Reward Ratio
input double             InpTP2_RR              = 2.5;              // TP2 Risk:Reward Ratio
input double             InpTP3_RR              = 3.5;              // TP3 Risk:Reward Ratio
input int                InpActiveTP            = 1;                // Order TP Target (1=TP1, 2=TP2, 3=TP3)
input bool               InpAutoTrailSL         = true;             // Auto-Trail SL (BE -> TP1 -> TP2)
input bool               InpEnableTrading       = true;             // Enable Live Order Execution
input bool               InpShowTradeLines      = true;             // Draw Entry / SL / TP Lines on Chart
input int                InpTradeLineBars       = 20;               // Entry/SL/TP Line Extension (Bars)
input bool               InpShowCommentHUD      = true;             // Show Fallback Chart Comment

//--- SMC Data Structures
struct SmcZone
{
   datetime time1;
   datetime time2;
   double   top;
   double   bottom;
   int      bias;            // 1 = bullish, -1 = bearish
   string   obj_name;
   datetime last_test_bar;
};

struct TfStructure
{
   string   tf_label;
   string   direction;
   string   context;
   string   close_in;
   color    dir_color;
};

struct TradeSignal
{
   bool     valid;
   bool     executed;
   int      direction;       // 1 = BUY, -1 = SELL
   string   trigger_type;    // "RETEST" or "BREAKOUT"
   datetime bar_time;
   double   entry;
   double   sl;
   double   tp1;
   double   tp2;
   double   tp3;
   int      prob_tp1;
   int      prob_tp2;
   int      prob_tp3;
   string   prob_reason;
   double   ob_top;
   double   ob_bottom;
};

//--- Trading & Overlay State
CTrade      g_trade;
SmcZone     g_obs[];
SmcZone     g_fvgs[];
TradeSignal g_active_signal;

datetime g_last_bar_time          = 0;
int      g_last_calc_bars         = 0;
int      g_total_trades_taken     = 0;
datetime g_last_opposite_block_bar= 0;

datetime g_index_h                = 0;
datetime g_index_l                = 0;
double   g_last_h_price           = 0.0;
double   g_last_l_price           = 0.0;
datetime g_last_h_time            = 0;
datetime g_last_l_time            = 0;

//--- Anchored VWAP State
datetime g_avwap_anchor_time      = 0;
double   g_avwap_current          = 0.0;
int      g_avwap_bias             = 0; // 1 = above AVWAP, -1 = below AVWAP
string   g_line_avwap             = "";

//--- Log deduplication state
datetime g_last_sweep_h_bar       = 0;
datetime g_last_sweep_l_bar       = 0;
datetime g_last_signal_bar        = 0;
bool     g_is_live_logging        = false;

// Trailing extremes for Strong/Weak High & Low
double   g_trailing_top           = 0.0;
double   g_trailing_bot           = 0.0;
datetime g_trailing_top_t         = 0;
datetime g_trailing_bot_t         = 0;
bool     g_trailing_init          = false;

int      g_trend                  = -1; // -1 = na, 0 = bearish, 1 = bullish
int      g_prev_trend             = -1;

//--- Last computed MTF biases & probability explanation
int      g_cur_h4_bias            = 0;
int      g_cur_m15_bias           = 0;
int      g_cur_m1_bias            = 0;
int      g_hud_prob_pct           = 50;
string   g_hud_prob_reason        = "Awaiting OB retest/breakout";

string   g_line_h                 = "";
string   g_line_h1                = "";
string   g_line_l                 = "";
string   g_line_l1                = "";
string   g_line_z                 = "";
string   g_line_up                = "";
string   g_line_dn                = "";
string   g_line_strong_h          = "";
string   g_line_strong_l          = "";
string   g_lbl_strong_h           = "";
string   g_lbl_strong_l           = "";

//--- Top-right TP probability reason HUD handles
string   g_hud_prob_hdr           = "";
string   g_hud_prob_lbl           = "";

//--- Entry / SL / TP line and label handles
string   g_tr_line_entry          = "";
string   g_tr_lbl_entry           = "";
string   g_tr_line_sl             = "";
string   g_tr_lbl_sl              = "";
string   g_tr_line_tp1            = "";
string   g_tr_lbl_tp1             = "";
string   g_tr_line_tp2            = "";
string   g_tr_lbl_tp2             = "";
string   g_tr_line_tp3            = "";
string   g_tr_lbl_tp3             = "";

string   g_mtf_cells[];

int      g_obj_seq                = 0;
double   g_prev_low               = 0.0;
double   g_prev_high              = 0.0;
bool     g_has_prev_bar           = false;

//--- Latest SMC levels
double   g_last_bull_ob_top       = 0.0;
double   g_last_bull_ob_bottom    = 0.0;
double   g_last_bear_ob_top       = 0.0;
double   g_last_bear_ob_bottom    = 0.0;
double   g_last_bull_fvg_top      = 0.0;
double   g_last_bull_fvg_bottom   = 0.0;
double   g_last_bear_fvg_top      = 0.0;
double   g_last_bear_fvg_bottom   = 0.0;

//+------------------------------------------------------------------+
//| Check whether terminal & EA Algo Trading are enabled             |
//+------------------------------------------------------------------+
bool IsAlgoTradingAllowed()
{
   bool term_ok = (bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED);
   bool mql_ok  = (bool)MQLInfoInteger(MQL_TRADE_ALLOWED);
   return (term_ok && mql_ok);
}

//+------------------------------------------------------------------+
//| Configure supported filling mode for current symbol              |
//+------------------------------------------------------------------+
void ConfigureSymbolFilling()
{
   uint filling = (uint)SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((filling & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      g_trade.SetTypeFilling(ORDER_FILLING_FOK);
   else if((filling & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      g_trade.SetTypeFilling(ORDER_FILLING_IOC);
   else
      g_trade.SetTypeFilling(ORDER_FILLING_RETURN);
}

//+------------------------------------------------------------------+
//| Unique object name                                               |
//+------------------------------------------------------------------+
string MakeName(const string tag)
{
   g_obj_seq++;
   return InpPrefix + tag + "_" + IntegerToString(g_obj_seq);
}

//+------------------------------------------------------------------+
//| Readable current timeframe label                                 |
//+------------------------------------------------------------------+
string CurrentTfLabel()
{
   switch(_Period)
   {
      case PERIOD_M1:  return "M1";
      case PERIOD_M5:  return "M5";
      case PERIOD_M15: return "M15";
      case PERIOD_M30: return "M30";
      case PERIOD_H1:  return "H1";
      case PERIOD_H4:  return "H4";
      case PERIOD_D1:  return "D1";
      case PERIOD_W1:  return "W1";
      case PERIOD_MN1: return "MN1";
      default:         return IntegerToString((int)_Period);
   }
}

//+------------------------------------------------------------------+
//| Format remaining time until candle close for a timeframe         |
//+------------------------------------------------------------------+
string FormatCandleClose(const ENUM_TIMEFRAMES tf)
{
   datetime bar_open = iTime(_Symbol, tf, 0);
   int period_sec    = PeriodSeconds(tf);
   if(bar_open <= 0 || period_sec <= 0)
      return "--:--";

   datetime now = TimeCurrent();
   long rem     = (long)(bar_open + period_sec) - (long)now;
   if(rem < 0)
      rem = 0;

   long days  = rem / 86400;
   long hours = (rem % 86400) / 3600;
   long mins  = (rem % 3600) / 60;
   long secs  = rem % 60;

   if(days > 0)
      return StringFormat("%dd %02dh %02dm", days, hours, mins);
   if(hours > 0)
      return StringFormat("%02dh %02dm %02ds", hours, mins, secs);
   return StringFormat("%02dm %02ds", mins, secs);
}

//+------------------------------------------------------------------+
//| Create or update trend line                                      |
//+------------------------------------------------------------------+
void SetTrendLine(string &name, const string tag,
                  datetime t1, double p1, datetime t2, double p2,
                  color clr, ENUM_LINE_STYLE style, int width, bool back = false)
{
   if(t1 <= 0 || t2 <= 0)
      return;

   if(name == "" || ObjectFind(0, name) < 0)
   {
      name = MakeName(tag);
      if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2))
      {
         name = "";
         return;
      }
   }
   else
   {
      ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
      ObjectSetDouble(0,  name, OBJPROP_PRICE, 0, p1);
      ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
      ObjectSetDouble(0,  name, OBJPROP_PRICE, 1, p2);
   }

   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, MathMax(1, width));
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, back);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

//+------------------------------------------------------------------+
//| Create or update SMC zone rectangle (OB / FVG)                   |
//+------------------------------------------------------------------+
void SetZoneRect(string &name, const string tag,
                 datetime t1, double top, datetime t2, double bottom,
                 color clr)
{
   if(t1 <= 0 || t2 <= 0)
      return;

   if(name == "" || ObjectFind(0, name) < 0)
   {
      name = MakeName(tag);
      if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, top, t2, bottom))
      {
         name = "";
         return;
      }
   }
   else
   {
      ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
      ObjectSetDouble(0,  name, OBJPROP_PRICE, 0, top);
      ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
      ObjectSetDouble(0,  name, OBJPROP_PRICE, 1, bottom);
   }

   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_FILL, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

//+------------------------------------------------------------------+
//| Create or update chart price/text label                          |
//+------------------------------------------------------------------+
void SetTextTag(string &name, const string tag,
                datetime t, double price, const string text, color clr,
                ENUM_ANCHOR_POINT anchor = ANCHOR_RIGHT)
{
   if(t <= 0)
      return;

   if(name == "" || ObjectFind(0, name) < 0)
   {
      name = MakeName(tag);
      if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, price))
      {
         name = "";
         return;
      }
   }
   else
   {
      ObjectSetInteger(0, name, OBJPROP_TIME, 0, t);
      ObjectSetDouble(0,  name, OBJPROP_PRICE, 0, price);
   }

   ObjectSetString(0,  name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0,  name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

//+------------------------------------------------------------------+
//| Delete chart object if present                                   |
//+------------------------------------------------------------------+
void DeleteObj(string &name)
{
   if(name != "" && ObjectFind(0, name) >= 0)
      ObjectDelete(0, name);
   name = "";
}

//+------------------------------------------------------------------+
//| Clear Entry / SL / TP lines & labels                             |
//+------------------------------------------------------------------+
void ClearTradeLines()
{
   DeleteObj(g_tr_line_entry); DeleteObj(g_tr_lbl_entry);
   DeleteObj(g_tr_line_sl);    DeleteObj(g_tr_lbl_sl);
   DeleteObj(g_tr_line_tp1);   DeleteObj(g_tr_lbl_tp1);
   DeleteObj(g_tr_line_tp2);   DeleteObj(g_tr_lbl_tp2);
   DeleteObj(g_tr_line_tp3);   DeleteObj(g_tr_lbl_tp3);
}

//+------------------------------------------------------------------+
//| Draw Entry, SL, TP1, TP2, TP3 lines & labels with probability %  |
//+------------------------------------------------------------------+
void DrawTradeLines(const TradeSignal &sig)
{
   if(!InpShowTradeLines || !sig.valid)
   {
      ClearTradeLines();
      return;
   }

   datetime bar_sec = (datetime)PeriodSeconds(_Period);
   if(bar_sec <= 0)
      bar_sec = 60;

   datetime t1 = (sig.bar_time > 0) ? sig.bar_time : iTime(_Symbol, _Period, 0);
   datetime t2 = t1 + bar_sec * MathMax(5, InpTradeLineBars);

   string dir_str = (sig.direction > 0) ? "BUY" : "SELL";

   SetTrendLine(g_tr_line_entry, "TR_ENTRY_L", t1, sig.entry, t2, sig.entry, clrDodgerBlue, STYLE_SOLID, 2);
   SetTextTag(g_tr_lbl_entry,    "TR_ENTRY_T", t2, sig.entry,
              StringFormat(" ENTRY (%s %s) %.*f", dir_str, sig.trigger_type, _Digits, sig.entry), clrDodgerBlue, ANCHOR_LEFT);

   SetTrendLine(g_tr_line_sl,    "TR_SL_L",    t1, sig.sl,    t2, sig.sl,    clrCrimson,    STYLE_DASH,  2);
   SetTextTag(g_tr_lbl_sl,       "TR_SL_T",    t2, sig.sl,
              StringFormat(" SL %.*f", _Digits, sig.sl), clrCrimson, ANCHOR_LEFT);

   SetTrendLine(g_tr_line_tp1,   "TR_TP1_L",   t1, sig.tp1,   t2, sig.tp1,   clrForestGreen, STYLE_DASH, 1);
   SetTextTag(g_tr_lbl_tp1,      "TR_TP1_T",   t2, sig.tp1,
              StringFormat(" TP1 (%.1fR) %.*f (%d%%)", InpTP1_RR, _Digits, sig.tp1, sig.prob_tp1), clrForestGreen, ANCHOR_LEFT);

   SetTrendLine(g_tr_line_tp2,   "TR_TP2_L",   t1, sig.tp2,   t2, sig.tp2,   clrForestGreen, STYLE_DOT,  1);
   SetTextTag(g_tr_lbl_tp2,      "TR_TP2_T",   t2, sig.tp2,
              StringFormat(" TP2 (%.1fR) %.*f (%d%%)", InpTP2_RR, _Digits, sig.tp2, sig.prob_tp2), clrForestGreen, ANCHOR_LEFT);

   SetTrendLine(g_tr_line_tp3,   "TR_TP3_L",   t1, sig.tp3,   t2, sig.tp3,   clrSeaGreen,    STYLE_DOT,  1);
   SetTextTag(g_tr_lbl_tp3,      "TR_TP3_T",   t2, sig.tp3,
              StringFormat(" TP3 (%.1fR) %.*f (%d%%)", InpTP3_RR, _Digits, sig.tp3, sig.prob_tp3), clrSeaGreen, ANCHOR_LEFT);
}

//+------------------------------------------------------------------+
//| Create or update corner HUD label                                |
//+------------------------------------------------------------------+
void SetCornerLabel(string &name, const string tag,
                    int x_dist, int y_dist, const string text,
                    color clr, int font_size = 9, const string font_name = "Arial",
                    ENUM_BASE_CORNER corner = CORNER_LEFT_LOWER,
                    ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_LOWER)
{
   if(name == "" || ObjectFind(0, name) < 0)
   {
      name = MakeName(tag);
      if(!ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
      {
         name = "";
         return;
      }
   }

   ObjectSetInteger(0, name, OBJPROP_CORNER, corner);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x_dist);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y_dist);
   ObjectSetString(0,  name, OBJPROP_FONT, font_name);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, font_size);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetString(0,  name, OBJPROP_TEXT, text);
}

//+------------------------------------------------------------------+
//| Draw Top-Right TP Probability Reason HUD                         |
//+------------------------------------------------------------------+
void UpdateTopRightReasonHud()
{
   if(!InpShowMTFHUD)
   {
      DeleteObj(g_hud_prob_hdr);
      DeleteObj(g_hud_prob_lbl);
      return;
   }

   string avwap_txt = InpUseAnchoredVWAP ? StringFormat("AVWAP %.*f (%s)", _Digits, g_avwap_current,
                      (g_avwap_bias > 0 ? "BULL" : (g_avwap_bias < 0 ? "BEAR" : "FLAT"))) : "AVWAP OFF";
   string prob_line = StringFormat("%s | TP Prob: %d%% | %s | %s",
                                   CurrentTfLabel(), g_hud_prob_pct, avwap_txt, g_hud_prob_reason);
   SetCornerLabel(g_hud_prob_hdr, "PR_TR_H", 16, 14, "AVWAP / OB Signal HUD", clrNavy,  9, "Arial Bold", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);
   SetCornerLabel(g_hud_prob_lbl, "PR_TR_T", 16, 32, prob_line,               clrBlack, 8, "Arial",      CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);
}

//+------------------------------------------------------------------+
//| Compute Anchored VWAP from latest anchor swing/OB                |
//+------------------------------------------------------------------+
void UpdateAnchoredVWAP(const MqlRates &rates[], const int copied)
{
   g_avwap_current = 0.0;
   g_avwap_bias    = 0;

   datetime anchor = 0;
   if(g_trend == 1 && g_last_l_time > 0)
      anchor = g_last_l_time;
   else if(g_trend == 0 && g_last_h_time > 0)
      anchor = g_last_h_time;
   else if(ArraySize(g_obs) > 0)
      anchor = g_obs[0].time1;
   else if(copied > 0)
      anchor = rates[0].time;

   g_avwap_anchor_time = anchor;
   if(copied <= 0 || anchor <= 0)
      return;

   int start_idx = 0;
   for(int i = copied - 1; i >= 0; i--)
   {
      if(rates[i].time <= anchor)
      {
         start_idx = i;
         break;
      }
   }

   double pv_sum  = 0.0;
   double vol_sum = 0.0;
   datetime last_t = rates[start_idx].time;
   double prev_vwap = 0.0;

   for(int i = start_idx; i < copied; i++)
   {
      double typical = (rates[i].high + rates[i].low + rates[i].close) / 3.0;
      double vol = (double)rates[i].real_volume;
      if(vol <= 0.0)
         vol = (double)rates[i].tick_volume;
      if(vol <= 0.0)
         vol = 1.0;

      pv_sum  += typical * vol;
      vol_sum += vol;
      double vwap_i = (vol_sum > 0.0) ? (pv_sum / vol_sum) : typical;

      if(InpShowAnchoredVWAP && InpUseAnchoredVWAP && i > start_idx)
      {
         string seg = "";
         SetTrendLine(seg, "AVWAP", last_t, prev_vwap, rates[i].time, vwap_i, InpAVWAPColor, STYLE_SOLID, InpAVWAPWidth, false);
      }

      prev_vwap = vwap_i;
      last_t    = rates[i].time;
      g_avwap_current = vwap_i;
   }

   if(g_avwap_current > 0.0)
   {
      double ref_close = (copied >= 2) ? rates[copied - 2].close : rates[copied - 1].close;
      if(ref_close > g_avwap_current)      g_avwap_bias = 1;
      else if(ref_close < g_avwap_current) g_avwap_bias = -1;
   }
}

//+------------------------------------------------------------------+
//| Range helpers on chronological arrays (index 0 = oldest)         |
//+------------------------------------------------------------------+
double HighestRange(const double &arr[], const int idx, const int len)
{
   int start = MathMax(0, idx - len + 1);
   double val = arr[start];
   for(int k = start + 1; k <= idx; k++)
      if(arr[k] > val)
         val = arr[k];
   return val;
}

double LowestRange(const double &arr[], const int idx, const int len)
{
   int start = MathMax(0, idx - len + 1);
   double val = arr[start];
   for(int k = start + 1; k <= idx; k++)
      if(arr[k] < val)
         val = arr[k];
   return val;
}

//+------------------------------------------------------------------+
//| Pip size helper                                                  |
//+------------------------------------------------------------------+
double PipSize()
{
   double point = _Point;
   if(_Digits == 3 || _Digits == 5)
      return point * 10.0;
   return point;
}

//+------------------------------------------------------------------+
//| Clamp integer helper                                             |
//+------------------------------------------------------------------+
int ClampInt(const int v, const int lo, const int hi)
{
   if(v < lo) return lo;
   if(v > hi) return hi;
   return v;
}

//+------------------------------------------------------------------+
//| Estimate TP hit probability (%) and human-readable reason        |
//+------------------------------------------------------------------+
void ComputeTpProbabilities(const int direction, const double entry, const double risk,
                            int &out_tp1, int &out_tp2, int &out_tp3, string &out_reason)
{
   int base_tp1 = (int)MathRound(100.0 / (1.0 + MathMax(0.1, InpTP1_RR)));
   int base_tp2 = (int)MathRound(100.0 / (1.0 + MathMax(0.1, InpTP2_RR)));
   int base_tp3 = (int)MathRound(100.0 / (1.0 + MathMax(0.1, InpTP3_RR)));

   int adj = 0;
   string reasons = "";

   bool trend_aligned = (direction > 0 && g_trend == 1) || (direction < 0 && g_trend == 0);
   bool trend_against = (direction > 0 && g_trend == 0) || (direction < 0 && g_trend == 1);
   if(trend_aligned)
   {
      adj += 12;
      reasons += "Trend aligned";
   }
   else if(trend_against)
   {
      adj -= 10;
      reasons += "Counter-trend";
   }
   else
   {
      reasons += "Neutral trend";
   }

   if(InpUseAnchoredVWAP && g_avwap_bias != 0)
   {
      if(g_avwap_bias == direction)
      {
         adj += 10;
         reasons += " + AVWAP aligned";
      }
      else
      {
         adj -= 12;
         reasons += " + AVWAP opposed";
      }
   }

   bool h4_ok  = (g_cur_h4_bias != 0 && g_cur_h4_bias == direction);
   bool m15_ok = (g_cur_m15_bias != 0 && g_cur_m15_bias == direction);
   if(h4_ok && m15_ok)
   {
      adj += 10;
      reasons += " + H4&M15";
   }
   else if(h4_ok || m15_ok)
   {
      adj += 5;
      reasons += h4_ok ? " + H4" : " + M15";
   }

   if(InpUseFVG)
   {
      bool has_fvg = false;
      for(int i = 0; i < ArraySize(g_fvgs); i++)
      {
         if(g_fvgs[i].bias == direction)
         {
            has_fvg = true;
            break;
         }
      }
      if(has_fvg)
      {
         adj += 6;
         reasons += " + FVG";
      }
   }

   double atr_val = 0.0;
   int atr_handle = iATR(_Symbol, _Period, 14);
   if(atr_handle != INVALID_HANDLE)
   {
      double buf[1];
      if(CopyBuffer(atr_handle, 0, 1, 1, buf) == 1)
         atr_val = buf[0];
      IndicatorRelease(atr_handle);
   }
   if(atr_val > 0.0 && risk > 0.0)
   {
      double tp1_dist = risk * InpTP1_RR;
      adj += (tp1_dist <= atr_val * 2.5) ? 4 : -4;
   }

   out_tp1 = ClampInt(base_tp1 + adj, 10, 92);
   out_tp2 = ClampInt(base_tp2 + adj - 4, 8, MathMax(8, out_tp1 - 5));
   out_tp3 = ClampInt(base_tp3 + adj - 8, 5, MathMax(5, out_tp2 - 5));
   out_reason = reasons;
}

//+------------------------------------------------------------------+
//| Reset swing, SMC, AVWAP, and HUD state                           |
//+------------------------------------------------------------------+
void ResetOverlayState()
{
   ObjectsDeleteAll(0, InpPrefix);
   ArrayResize(g_obs, 0);
   ArrayResize(g_fvgs, 0);
   ArrayResize(g_mtf_cells, 0);

   g_active_signal.valid        = false;
   g_active_signal.executed     = false;
   g_index_h                    = 0;
   g_index_l                    = 0;
   g_last_h_price               = 0.0;
   g_last_l_price               = 0.0;
   g_last_h_time                = 0;
   g_last_l_time                = 0;
   g_avwap_anchor_time          = 0;
   g_avwap_current              = 0.0;
   g_avwap_bias                 = 0;
   g_line_avwap                 = "";
   g_last_sweep_h_bar           = 0;
   g_last_sweep_l_bar           = 0;
   g_last_signal_bar            = 0;
   g_last_opposite_block_bar    = 0;
   g_trailing_top               = 0.0;
   g_trailing_bot               = 0.0;
   g_trailing_top_t             = 0;
   g_trailing_bot_t             = 0;
   g_trailing_init              = false;
   g_trend                      = -1;
   g_prev_trend                 = -1;
   g_line_h                     = "";
   g_line_h1                    = "";
   g_line_l                     = "";
   g_line_l1                    = "";
   g_line_z                     = "";
   g_line_up                    = "";
   g_line_dn                    = "";
   g_line_strong_h              = "";
   g_line_strong_l              = "";
   g_lbl_strong_h               = "";
   g_lbl_strong_l               = "";
   g_hud_prob_hdr               = "";
   g_hud_prob_lbl               = "";
   g_tr_line_entry              = ""; g_tr_lbl_entry = "";
   g_tr_line_sl                 = ""; g_tr_lbl_sl    = "";
   g_tr_line_tp1                = ""; g_tr_lbl_tp1   = "";
   g_tr_line_tp2                = ""; g_tr_lbl_tp2   = "";
   g_tr_line_tp3                = ""; g_tr_lbl_tp3   = "";
   g_has_prev_bar               = false;
   g_last_calc_bars             = 0;

   g_last_bull_ob_top           = 0.0; g_last_bull_ob_bottom  = 0.0;
   g_last_bear_ob_top           = 0.0; g_last_bear_ob_bottom  = 0.0;
   g_last_bull_fvg_top          = 0.0; g_last_bull_fvg_bottom = 0.0;
   g_last_bear_fvg_top          = 0.0; g_last_bear_fvg_bottom = 0.0;
}

//+------------------------------------------------------------------+
//| Position helpers scoped to this bot's MagicNumber & Symbol       |
//+------------------------------------------------------------------+
int CountOpenPositions(const int direction = 0)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(direction == 0 || (direction > 0 && type == POSITION_TYPE_BUY) || (direction < 0 && type == POSITION_TYPE_SELL))
         count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Prevent rushing opposite signals when aligned with trend/trade   |
//+------------------------------------------------------------------+
bool IsOppositeSignalBlocked(const int candidate_dir, const datetime bar_time)
{
   int active_dir = 0;
   if(CountOpenPositions(1) > 0)       active_dir = 1;
   else if(CountOpenPositions(-1) > 0) active_dir = -1;
   else if(g_active_signal.valid && !g_active_signal.executed)
      active_dir = g_active_signal.direction;

   if(active_dir == 0 || candidate_dir == active_dir)
      return false;

   bool active_with_trend = (active_dir > 0 && g_trend == 1) || (active_dir < 0 && g_trend == 0);
   if(InpLockOppositeOnTrendTrade && active_with_trend && CountOpenPositions(active_dir) > 0)
   {
      if(g_is_live_logging && g_last_opposite_block_bar != bar_time)
      {
         g_last_opposite_block_bar = bar_time;
         PrintFormat("[SIGNAL GUARD] Blocked %s signal; trend-aligned %s position active",
                     (candidate_dir > 0 ? "BUY" : "SELL"), (active_dir > 0 ? "BUY" : "SELL"));
      }
      return true;
   }

   if(InpOppositeCooldownBars > 0 && g_active_signal.bar_time > 0)
   {
      int sec = PeriodSeconds(_Period);
      if(sec <= 0) sec = 60;
      long bars_elapsed = ((long)bar_time - (long)g_active_signal.bar_time) / sec;
      if(bars_elapsed < InpOppositeCooldownBars)
      {
         if(g_is_live_logging && g_last_opposite_block_bar != bar_time)
         {
            g_last_opposite_block_bar = bar_time;
            PrintFormat("[SIGNAL GUARD] Opposite cooldown (%d/%d bars elapsed)", (int)bars_elapsed, InpOppositeCooldownBars);
         }
         return true;
      }
   }

   return false;
}

//+------------------------------------------------------------------+
//| Helper: convert int bias to readable label                       |
//+------------------------------------------------------------------+
string BiasText(const int bias)
{
   if(bias > 0) return "Bullish";
   if(bias < 0) return "Bearish";
   return "Neutral";
}

//+------------------------------------------------------------------+
//| Helper: detect last confirmed swing shift on a timeframe         |
//+------------------------------------------------------------------+
int GetLastSwingShift(const ENUM_TIMEFRAMES tf, const int lookback = 40)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int copied = CopyRates(_Symbol, tf, 0, lookback, r);
   if(copied < 6)
      return 0;

   int last_dir = 0;
   for(int i = 3; i < copied - 1; i++)
   {
      bool ph = (r[i].high > r[i - 1].high && r[i].high > r[i - 2].high && r[i].high >= r[i + 1].high);
      bool pl = (r[i].low  < r[i - 1].low  && r[i].low  < r[i - 2].low  && r[i].low  <= r[i + 1].low);
      if(ph) last_dir = -1;
      if(pl) last_dir =  1;
   }
   return last_dir;
}

TfStructure EvaluateWeekly()
{
   TfStructure res;
   res.tf_label = "Weekly"; res.direction = "Neutral"; res.context = "No sweep | neutral";
   res.close_in = FormatCandleClose(PERIOD_W1); res.dir_color = clrDimGray;
   MqlRates r[]; ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, PERIOD_W1, 0, 6, r) < 3) return res;
   int bias = (r[1].close > r[2].high) ? 1 : ((r[1].close < r[2].low) ? -1 : ((r[1].close >= r[1].open) ? 1 : -1));
   res.direction = BiasText(bias);
   res.dir_color = (bias > 0) ? clrForestGreen : clrCrimson;
   res.context   = (bias > 0) ? "bullish bias" : "bearish bias";
   return res;
}

TfStructure EvaluateDaily()
{
   TfStructure res;
   res.tf_label = "Daily"; res.direction = "Neutral"; res.context = "Inside prev day";
   res.close_in = FormatCandleClose(PERIOD_D1); res.dir_color = clrDimGray;
   MqlRates r[]; ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, PERIOD_D1, 0, 4, r) < 3) return res;
   bool bull = (r[1].close > r[2].high) || (r[1].close >= 0.5 * (r[2].high + r[2].low) && r[1].close >= r[2].low);
   res.direction = bull ? "Bullish" : "Bearish";
   res.dir_color = bull ? clrForestGreen : clrCrimson;
   res.context   = bull ? "above prev ref" : "below prev ref";
   return res;
}

TfStructure EvaluateH4(int &out_bias)
{
   TfStructure res;
   res.tf_label = "H4"; res.direction = "Neutral"; res.context = "Accumulating";
   res.close_in = FormatCandleClose(PERIOD_H4); res.dir_color = clrDimGray;
   out_bias = GetLastSwingShift(PERIOD_H4, 30);
   res.direction = BiasText(out_bias);
   res.dir_color = (out_bias > 0) ? clrForestGreen : (out_bias < 0 ? clrCrimson : clrDimGray);
   return res;
}

TfStructure EvaluateM15(const int h4_bias, int &out_bias)
{
   TfStructure res;
   res.tf_label = "M15"; res.direction = "Neutral"; res.context = "Not aligned with H4";
   res.close_in = FormatCandleClose(PERIOD_M15); res.dir_color = clrDimGray;
   out_bias = GetLastSwingShift(PERIOD_M15, 36);
   res.direction = BiasText(out_bias);
   res.dir_color = (out_bias > 0) ? clrForestGreen : clrCrimson;
   res.context   = (h4_bias != 0 && out_bias == h4_bias) ? "Aligned with H4" : "Not aligned with H4";
   return res;
}

TfStructure EvaluateM5(const int m1_bias)
{
   TfStructure res;
   res.tf_label = "M5"; res.direction = "Neutral"; res.context = "Not aligned with M1";
   res.close_in = FormatCandleClose(PERIOD_M5); res.dir_color = clrDimGray;
   int shift = GetLastSwingShift(PERIOD_M5, 20);
   res.direction = BiasText(shift);
   res.dir_color = (shift > 0) ? clrForestGreen : clrCrimson;
   res.context   = (m1_bias != 0 && shift == m1_bias) ? "Aligned with M1" : "Not aligned with M1";
   return res;
}

TfStructure EvaluateM1(const int m15_bias, int &out_bias)
{
   TfStructure res;
   res.tf_label = "M1"; res.direction = "Neutral"; res.context = "No shift";
   res.close_in = FormatCandleClose(PERIOD_M1); res.dir_color = clrDimGray;
   out_bias = GetLastSwingShift(PERIOD_M1, 20);
   res.direction = BiasText(out_bias);
   res.dir_color = (out_bias > 0) ? clrForestGreen : clrCrimson;
   res.context   = (m15_bias != 0 && out_bias == m15_bias) ? "Aligned with M15" : "Not aligned with M15";
   return res;
}

void SetMtfRow(const int slot, const int x0, const int y_row,
               const string tf_txt, const string dir_txt, const color dir_clr,
               const string ctx_txt, const string close_txt)
{
   if(slot * 4 + 3 >= ArraySize(g_mtf_cells))
      ArrayResize(g_mtf_cells, slot * 4 + 4);

   SetCornerLabel(g_mtf_cells[slot * 4 + 0], "MTF_TF",  x0,       y_row, tf_txt,    clrBlack,         8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[slot * 4 + 1], "MTF_DIR", x0 + 72,  y_row, dir_txt,   dir_clr,          8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[slot * 4 + 2], "MTF_CTX", x0 + 146, y_row, ctx_txt,   clrDarkSlateGray, 8, "Arial",      CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[slot * 4 + 3], "MTF_CLS", x0 + 385, y_row, close_txt, clrNavy,          8, "Arial",      CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
}

void UpdateMtfHud()
{
   if(!InpShowMTFHUD)
   {
      for(int i = 0; i < ArraySize(g_mtf_cells); i++)
         DeleteObj(g_mtf_cells[i]);
      ArrayResize(g_mtf_cells, 0);
      UpdateTopRightReasonHud();
      return;
   }

   int h4_bias = 0, m15_bias = 0, m1_bias = 0;
   TfStructure bias_w1 = EvaluateWeekly();
   TfStructure bias_d1 = EvaluateDaily();
   TfStructure ms_h4   = EvaluateH4(h4_bias);
   TfStructure ms_m15  = EvaluateM15(h4_bias, m15_bias);
   TfStructure ms_m1   = EvaluateM1(m15_bias, m1_bias);
   TfStructure ms_m5   = EvaluateM5(m1_bias);

   g_cur_h4_bias = h4_bias; g_cur_m15_bias = m15_bias; g_cur_m1_bias = m1_bias;

   if(g_active_signal.valid)
   {
      g_hud_prob_pct    = g_active_signal.prob_tp1;
      g_hud_prob_reason = g_active_signal.trigger_type + " | " + g_active_signal.prob_reason;
   }
   else
   {
      int dir_guess = (g_avwap_bias != 0) ? g_avwap_bias : ((g_trend == 1) ? 1 : -1);
      int p1 = 50, p2 = 35, p3 = 25;
      string rsn = "";
      ComputeTpProbabilities(dir_guess, 0.0, 0.0, p1, p2, p3, rsn);
      g_hud_prob_pct    = p1;
      g_hud_prob_reason = rsn;
   }

   int x0 = InpHudX, r = InpHudY;
   SetMtfRow(5, x0, r, ms_m1.tf_label,   ms_m1.direction,   ms_m1.dir_color,   ms_m1.context,   ms_m1.close_in); r += 20;
   SetMtfRow(4, x0, r, ms_m5.tf_label,   ms_m5.direction,   ms_m5.dir_color,   ms_m5.context,   ms_m5.close_in); r += 20;
   SetMtfRow(3, x0, r, ms_m15.tf_label,  ms_m15.direction,  ms_m15.dir_color,  ms_m15.context,  ms_m15.close_in); r += 20;
   SetMtfRow(2, x0, r, ms_h4.tf_label,   ms_h4.direction,   ms_h4.dir_color,   ms_h4.context,   ms_h4.close_in); r += 22;

   int hdr_idx = 24;
   if(ArraySize(g_mtf_cells) < hdr_idx + 10) ArrayResize(g_mtf_cells, hdr_idx + 10);
   SetCornerLabel(g_mtf_cells[hdr_idx + 0], "MS_H",  x0,       r + 16, "Market structure", clrNavy,  9, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 1], "MS_TF", x0,       r,      "TF",               clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 2], "MS_DR", x0 + 72,  r,      "Direction",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 3], "MS_CX", x0 + 146, r,      "Context",          clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 4], "MS_CL", x0 + 385, r,      "Closes In",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   r += 38;

   SetMtfRow(1, x0, r, bias_d1.tf_label, bias_d1.direction, bias_d1.dir_color, bias_d1.context, bias_d1.close_in); r += 20;
   SetMtfRow(0, x0, r, bias_w1.tf_label, bias_w1.direction, bias_w1.dir_color, bias_w1.context, bias_w1.close_in); r += 22;

   SetCornerLabel(g_mtf_cells[hdr_idx + 5], "BD_H",  x0,       r + 16, "Bias Direction", clrNavy,  9, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 6], "BD_TF", x0,       r,      "TF",             clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 7], "BD_DR", x0 + 72,  r,      "Direction",      clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 8], "BD_CX", x0 + 146, r,      "Context",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 9], "BD_CL", x0 + 385, r,      "Closes In",      clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);

   UpdateTopRightReasonHud();
}

void BuildSignalLevels(TradeSignal &sig, const int direction, const string trigger_type,
                       const datetime bar_time, const double entry, const double ob_top, const double ob_bottom)
{
   double pip = PipSize(), buffer = InpSLBufferPips * pip, sl = 0.0;
   if(InpStopLossPips > 0.0)
      sl = (direction > 0) ? (entry - InpStopLossPips * pip) : (entry + InpStopLossPips * pip);
   else
      sl = (direction > 0) ? (ob_bottom - buffer) : (ob_top + buffer);

   double risk = MathAbs(entry - sl);
   if(risk <= _Point) risk = 10.0 * pip;

   sig.valid = true; sig.executed = false; sig.direction = direction; sig.trigger_type = trigger_type;
   sig.bar_time = bar_time; sig.entry = NormalizeDouble(entry, _Digits); sig.sl = NormalizeDouble(sl, _Digits);
   sig.ob_top = ob_top; sig.ob_bottom = ob_bottom;

   sig.tp1 = NormalizeDouble((direction > 0) ? (entry + risk * InpTP1_RR) : (entry - risk * InpTP1_RR), _Digits);
   sig.tp2 = NormalizeDouble((direction > 0) ? (entry + risk * InpTP2_RR) : (entry - risk * InpTP2_RR), _Digits);
   sig.tp3 = NormalizeDouble((direction > 0) ? (entry + risk * InpTP3_RR) : (entry - risk * InpTP3_RR), _Digits);

   ComputeTpProbabilities(direction, entry, risk, sig.prob_tp1, sig.prob_tp2, sig.prob_tp3, sig.prob_reason);
}

void PushOrderBlock(const datetime t1, const datetime t2, const double top, const double bottom, const int bias)
{
   int n = ArraySize(g_obs);
   if(n >= 100) { DeleteObj(g_obs[n - 1].obj_name); ArrayResize(g_obs, n - 1); n--; }
   ArrayResize(g_obs, n + 1);
   for(int i = n; i > 0; i--) g_obs[i] = g_obs[i - 1];
   g_obs[0].time1 = t1; g_obs[0].time2 = t2; g_obs[0].top = MathMax(top, bottom); g_obs[0].bottom = MathMin(top, bottom);
   g_obs[0].bias = bias; g_obs[0].obj_name = ""; g_obs[0].last_test_bar = 0;
   if(bias > 0) { g_last_bull_ob_top = g_obs[0].top; g_last_bull_ob_bottom = g_obs[0].bottom; }
   else         { g_last_bear_ob_top = g_obs[0].top; g_last_bear_ob_bottom = g_obs[0].bottom; }
}

void PushFVG(const datetime t1, const datetime t2, const double top, const double bottom, const int bias)
{
   if(!InpUseFVG) return;
   int n = ArraySize(g_fvgs);
   if(n >= 100) { DeleteObj(g_fvgs[n - 1].obj_name); ArrayResize(g_fvgs, n - 1); n--; }
   ArrayResize(g_fvgs, n + 1);
   for(int i = n; i > 0; i--) g_fvgs[i] = g_fvgs[i - 1];
   g_fvgs[0].time1 = t1; g_fvgs[0].time2 = t2; g_fvgs[0].top = MathMax(top, bottom); g_fvgs[0].bottom = MathMin(top, bottom);
   g_fvgs[0].bias = bias; g_fvgs[0].obj_name = ""; g_fvgs[0].last_test_bar = 0;
   if(bias > 0) { g_last_bull_fvg_top = g_fvgs[0].top; g_last_bull_fvg_bottom = g_fvgs[0].bottom; }
   else         { g_last_bear_fvg_top = g_fvgs[0].top; g_last_bear_fvg_bottom = g_fvgs[0].bottom; }
}

bool HasActiveFVGConfluence(const int direction)
{
   if(!InpUseFVG || !InpRequireFVGConfluence) return true;
   for(int i = 0; i < ArraySize(g_fvgs); i++)
      if(g_fvgs[i].bias == direction) return true;
   return false;
}

bool PassesAVWAPFilter(const int direction, const double close_price)
{
   if(!InpUseAnchoredVWAP || g_avwap_current <= 0.0) return true;
   if(direction > 0) return (close_price >= g_avwap_current);
   if(direction < 0) return (close_price <= g_avwap_current);
   return true;
}

void UpdateSmcZones(const MqlRates &rates[], const int copied)
{
   datetime last_time = rates[copied - 1].time;
   datetime bar_sec   = (copied >= 2) ? (rates[copied - 1].time - rates[copied - 2].time) : (datetime)PeriodSeconds(_Period);
   if(bar_sec <= 0) bar_sec = 60;
   double cur_high = rates[copied - 1].high, cur_low = rates[copied - 1].low;

   for(int i = ArraySize(g_obs) - 1; i >= 0; i--)
   {
      bool mitigated = (g_obs[i].bias < 0 && cur_high > g_obs[i].top) || (g_obs[i].bias > 0 && cur_low < g_obs[i].bottom);
      if(mitigated)
      {
         DeleteObj(g_obs[i].obj_name);
         for(int j = i; j < ArraySize(g_obs) - 1; j++) g_obs[j] = g_obs[j + 1];
         ArrayResize(g_obs, ArraySize(g_obs) - 1);
      }
   }

   for(int i = 0; i < ArraySize(g_obs); i++)
   {
      if(!InpShowOB || i >= InpMaxOB) { DeleteObj(g_obs[i].obj_name); continue; }
      color clr = (g_obs[i].bias > 0) ? InpBullOBColor : InpBearOBColor;
      SetZoneRect(g_obs[i].obj_name, "OB", g_obs[i].time1, g_obs[i].top, last_time + bar_sec * 2, g_obs[i].bottom, clr);
   }

   for(int i = ArraySize(g_fvgs) - 1; i >= 0; i--)
   {
      bool mitigated = !InpUseFVG || (g_fvgs[i].bias > 0 && cur_low < g_fvgs[i].bottom) || (g_fvgs[i].bias < 0 && cur_high > g_fvgs[i].top);
      if(mitigated)
      {
         DeleteObj(g_fvgs[i].obj_name);
         for(int j = i; j < ArraySize(g_fvgs) - 1; j++) g_fvgs[j] = g_fvgs[j + 1];
         ArrayResize(g_fvgs, ArraySize(g_fvgs) - 1);
      }
   }

   for(int i = 0; i < ArraySize(g_fvgs); i++)
   {
      if(!InpUseFVG || !InpShowFVG || i >= InpMaxFVG) { DeleteObj(g_fvgs[i].obj_name); continue; }
      color clr = (g_fvgs[i].bias > 0) ? InpBullFVGColor : InpBearFVGColor;
      datetime ext_t = MathMax(g_fvgs[i].time2, last_time + bar_sec * MathMax(1, InpFVGExtendBars));
      SetZoneRect(g_fvgs[i].obj_name, "FVG", g_fvgs[i].time1, g_fvgs[i].top, ext_t, g_fvgs[i].bottom, clr);
   }

   //--- OB-only confirmed retest or confirmed breakout signal generation
   if(g_is_live_logging && copied >= 3)
   {
      MqlRates closed_bar = rates[copied - 2];
      if(closed_bar.time != g_last_signal_bar)
      {
         for(int i = 0; i < ArraySize(g_obs); i++)
         {
            int dir = g_obs[i].bias;
            bool touched_ob = (closed_bar.low <= g_obs[i].top && closed_bar.high >= g_obs[i].bottom);

            bool confirmed_retest = false;
            bool confirmed_breakout = false;

            if(dir > 0)
            {
               confirmed_retest   = touched_ob && (closed_bar.close > g_obs[i].bottom) && (closed_bar.close > closed_bar.open);
               confirmed_breakout = (closed_bar.close > g_obs[i].top) && (closed_bar.close > closed_bar.open) && (rates[copied - 3].close <= g_obs[i].top);
            }
            else if(dir < 0)
            {
               confirmed_retest   = touched_ob && (closed_bar.close < g_obs[i].top) && (closed_bar.close < closed_bar.open);
               confirmed_breakout = (closed_bar.close < g_obs[i].bottom) && (closed_bar.close < closed_bar.open) && (rates[copied - 3].close >= g_obs[i].bottom);
            }

            string trig = "";
            if(InpSignalMode == OB_SIG_RETEST_ONLY && confirmed_retest)           trig = "RETEST";
            else if(InpSignalMode == OB_SIG_BREAKOUT_ONLY && confirmed_breakout) trig = "BREAKOUT";
            else if(InpSignalMode == OB_SIG_RETEST_OR_BREAKOUT)
            {
               if(confirmed_breakout) trig = "BREAKOUT";
               else if(confirmed_retest) trig = "RETEST";
            }

            if(trig == "") continue;
            if(!PassesAVWAPFilter(dir, closed_bar.close)) continue;
            if(!HasActiveFVGConfluence(dir)) continue;
            if(IsOppositeSignalBlocked(dir, closed_bar.time)) continue;

            double entry_px = (trig == "RETEST" && InpEnterOnRetest)
                              ? ((dir > 0) ? g_obs[i].top : g_obs[i].bottom)
                              : SymbolInfoDouble(_Symbol, dir > 0 ? SYMBOL_ASK : SYMBOL_BID);
            if(entry_px <= 0.0) entry_px = closed_bar.close;

            BuildSignalLevels(g_active_signal, dir, trig, closed_bar.time, entry_px, g_obs[i].top, g_obs[i].bottom);
            DrawTradeLines(g_active_signal);
            PrintFormat("[OB %s SIGNAL] %s %s | Entry:%.*f SL:%.*f TP1:%.*f (%d%%) | AVWAP:%.*f",
                        trig, (dir > 0 ? "BUY" : "SELL"), _Symbol, _Digits, g_active_signal.entry,
                        _Digits, g_active_signal.sl, _Digits, g_active_signal.tp1, g_active_signal.prob_tp1,
                        _Digits, g_avwap_current);
            g_last_signal_bar = closed_bar.time;
            break;
         }
      }
   }

   if(g_active_signal.valid) DrawTradeLines(g_active_signal);
}

void UpdateOverlay(const bool full_rebuild)
{
   g_is_live_logging = !full_rebuild;
   MqlRates rates[]; ArraySetAsSeries(rates, false);
   int available = Bars(_Symbol, _Period);
   int eff_len   = MathMax(5, MathMin(InpSwingLength, MathMax(5, available / 4)));
   if(available < eff_len + 3) return;
   int copied = CopyRates(_Symbol, _Period, 0, MathMin(available, InpMaxBarsScan), rates);
   if(copied < eff_len + 3) return;

   double high_arr[], low_arr[];
   ArrayResize(high_arr, copied); ArrayResize(low_arr, copied);
   for(int k = 0; k < copied; k++) { high_arr[k] = rates[k].high; low_arr[k] = rates[k].low; }

   int start;
   if(full_rebuild || g_last_calc_bars == 0 || copied < g_last_calc_bars)
   {
      ResetOverlayState();
      start = 2;
   }
   else
   {
      start = MathMax(2, g_last_calc_bars - 2);
   }

   for(int i = start; i < copied; i++)
   {
      double upper = HighestRange(high_arr, i, eff_len), lower = LowestRange(low_arr, i, eff_len);
      double upper_prev = HighestRange(high_arr, i - 1, eff_len), lower_prev = LowestRange(low_arr, i - 1, eff_len);
      if(high_arr[i - 1] == upper_prev && high_arr[i] < upper) g_index_h = rates[i - 1].time;
      if(low_arr[i - 1]  == lower_prev && low_arr[i]  > lower) g_index_l = rates[i - 1].time;

      g_prev_trend = g_trend;
      if(high_arr[i] == upper) g_trend = 1;
      if(low_arr[i]  == lower) g_trend = 0;

      if(!g_trailing_init) { g_trailing_top = rates[i].high; g_trailing_bot = rates[i].low; g_trailing_top_t = rates[i].time; g_trailing_bot_t = rates[i].time; g_trailing_init = true; }
      else {
         if(rates[i].high >= g_trailing_top) { g_trailing_top = rates[i].high; g_trailing_top_t = rates[i].time; }
         if(rates[i].low  <= g_trailing_bot) { g_trailing_bot = rates[i].low;  g_trailing_bot_t = rates[i].time; }
      }

      if(g_trend == 0 && g_prev_trend == 1)
      {
         if(!InpHistoryLevels) { DeleteObj(g_line_h); DeleteObj(g_line_h1); }
         datetime x1 = (g_index_h > 0) ? g_index_h : rates[i - 1].time;
         g_last_h_time = x1; g_last_h_price = upper;
         if(InpLevels) { string tmp = ""; SetTrendLine(tmp, "LH", x1, upper, rates[i].time, upper, InpUpperColor, STYLE_SOLID, 2); g_line_h = tmp; }
         int lb_start = MathMax(0, i - InpOBLookback), ob_idx = lb_start;
         for(int k = lb_start + 1; k <= i; k++) if(rates[k].high > rates[ob_idx].high) ob_idx = k;
         PushOrderBlock(rates[ob_idx].time, rates[i].time, rates[ob_idx].high, rates[ob_idx].low, -1);
      }

      if(g_trend == 1 && g_prev_trend == 0)
      {
         if(!InpHistoryLevels) { DeleteObj(g_line_l); DeleteObj(g_line_l1); }
         datetime x1 = (g_index_l > 0) ? g_index_l : rates[i - 1].time;
         g_last_l_time = x1; g_last_l_price = lower;
         if(InpLevels) { string tmp = ""; SetTrendLine(tmp, "LL", x1, lower, rates[i].time, lower, InpLowerColor, STYLE_SOLID, 2); g_line_l = tmp; }
         int lb_start = MathMax(0, i - InpOBLookback), ob_idx = lb_start;
         for(int k = lb_start + 1; k <= i; k++) if(rates[k].low < rates[ob_idx].low) ob_idx = k;
         PushOrderBlock(rates[ob_idx].time, rates[i].time, rates[ob_idx].high, rates[ob_idx].low, 1);
      }

      if(InpUseFVG && i >= 2)
      {
         if(rates[i].low > rates[i - 2].high && rates[i - 1].close > rates[i - 2].high && rates[i - 1].close > rates[i - 1].open)
            PushFVG(rates[i - 1].time, rates[i].time, rates[i].low, rates[i - 2].high, 1);
         if(rates[i].high < rates[i - 2].low && rates[i - 1].close < rates[i - 2].low && rates[i - 1].close < rates[i - 1].open)
            PushFVG(rates[i - 1].time, rates[i].time, rates[i - 2].low, rates[i].high, -1);
      }
   }

   UpdateAnchoredVWAP(rates, copied);
   UpdateSmcZones(rates, copied);
   UpdateMtfHud();

   if(InpShowCommentHUD)
   {
      Comment("RoverGray_Zee_007 (1M/AVWAP) | Algo: ", (IsAlgoTradingAllowed() ? "ON" : "OFF"),
              " | Exec: ", (InpEnableTrading ? "ON" : "OFF"),
              " | AVWAP: ", DoubleToString(g_avwap_current, _Digits),
              " | FVG: ", (InpUseFVG ? "ON" : "OFF"),
              " | OB: ", ArraySize(g_obs),
              " | Open: ", CountOpenPositions(), "/", InpMaxConcurrentTrades,
              " | Total: ", g_total_trades_taken, "/", InpMaxTotalTrades);
   }

   g_last_calc_bars = copied;
   ChartRedraw(0);
}

void ManageTrailingStopLoss()
{
   if(!InpAutoTrailSL || !g_active_signal.valid) return;
   MqlTick tick; if(!SymbolInfoTick(_Symbol, tick)) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double open_price = PositionGetDouble(POSITION_PRICE_OPEN), cur_sl = PositionGetDouble(POSITION_SL), cur_tp = PositionGetDouble(POSITION_TP), desired_sl = cur_sl;
      if(type == POSITION_TYPE_BUY)
      {
         if(g_active_signal.tp3 > 0.0 && tick.bid >= g_active_signal.tp3) desired_sl = g_active_signal.tp2;
         else if(g_active_signal.tp2 > 0.0 && tick.bid >= g_active_signal.tp2) desired_sl = g_active_signal.tp1;
         else if(g_active_signal.tp1 > 0.0 && tick.bid >= g_active_signal.tp1) desired_sl = open_price;
         desired_sl = NormalizeDouble(desired_sl, _Digits);
         if(desired_sl > cur_sl + _Point * 0.5 && desired_sl < tick.bid) g_trade.PositionModify(ticket, desired_sl, cur_tp);
      }
      else if(type == POSITION_TYPE_SELL)
      {
         if(g_active_signal.tp3 > 0.0 && tick.ask <= g_active_signal.tp3) desired_sl = g_active_signal.tp2;
         else if(g_active_signal.tp2 > 0.0 && tick.ask <= g_active_signal.tp2) desired_sl = g_active_signal.tp1;
         else if(g_active_signal.tp1 > 0.0 && tick.ask <= g_active_signal.tp1) desired_sl = open_price;
         desired_sl = NormalizeDouble(desired_sl, _Digits);
         if(desired_sl < cur_sl - _Point * 0.5 && desired_sl > tick.ask) g_trade.PositionModify(ticket, desired_sl, cur_tp);
      }
   }
}

void RunTradingLogic(const bool is_new_bar)
{
   ManageTrailingStopLoss();
   if(!g_active_signal.valid || g_active_signal.executed || !InpEnableTrading) return;
   if(!IsAlgoTradingAllowed()) return;
   if(InpStrictM1Only && _Period != InpDefaultTimeframe) return;
   if(InpMaxTotalTrades > 0 && g_total_trades_taken >= InpMaxTotalTrades) return;
   if(CountOpenPositions() >= MathMax(1, InpMaxConcurrentTrades)) return;

   bool ready = false;
   if(InpEnterOnRetest && g_active_signal.trigger_type == "RETEST")
   {
      MqlTick tick; if(!SymbolInfoTick(_Symbol, tick)) return;
      ready = (g_active_signal.direction > 0)
              ? (tick.ask <= g_active_signal.ob_top && tick.ask >= g_active_signal.ob_bottom)
              : (tick.bid >= g_active_signal.ob_bottom && tick.bid <= g_active_signal.ob_top);
   }
   else ready = is_new_bar;

   if(!ready) return;

   double tp = g_active_signal.tp1;
   if(InpActiveTP == 2) tp = g_active_signal.tp2;
   else if(InpActiveTP == 3) tp = g_active_signal.tp3;

   MqlTick tick; if(!SymbolInfoTick(_Symbol, tick)) return;

   bool ok = (g_active_signal.direction > 0)
             ? g_trade.Buy(InpLotSize, _Symbol, tick.ask, g_active_signal.sl, tp, "GH_AVWAP_OB_BUY")
             : g_trade.Sell(InpLotSize, _Symbol, tick.bid, g_active_signal.sl, tp, "GH_AVWAP_OB_SELL");
   if(ok) { g_total_trades_taken++; g_active_signal.executed = true; }
}

int OnInit()
{
   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   ConfigureSymbolFilling();
   if(!IsAlgoTradingAllowed())
      Print("[WARN] Algo Trading is disabled in MT5 terminal or EA properties.");
   EventSetTimer(1);
   UpdateOverlay(true);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { EventKillTimer(); Comment(""); ObjectsDeleteAll(0, InpPrefix); ChartRedraw(0); }

void OnTimer() { if(g_last_calc_bars == 0) UpdateOverlay(true); else { UpdateMtfHud(); ManageTrailingStopLoss(); } }

void OnTick()
{
   datetime current_bar_time = iTime(_Symbol, _Period, 0);
   bool is_new_bar = (current_bar_time != 0 && current_bar_time != g_last_bar_time);
   if(is_new_bar) g_last_bar_time = current_bar_time;
   UpdateOverlay(false);
   RunTradingLogic(is_new_bar);
}
