//+------------------------------------------------------------------+
//|                                            RoverGray_Zee_v2.mq5    |
//|  MT5 EA: Swing H/L, Strong/Weak, OB, FVG, Bottom-Left HUD        |
//+------------------------------------------------------------------+
#property copyright "Ported for MetaTrader 5"
#property version   "1.43"
#property strict

#include <Trade\Trade.mqh>

//--- Swing / Chart Overlay Inputs
input int      InpSwingLength      = 50;             // Swing Length (lower if testing sparse history)
input bool     InpLevels           = true;           // Show Swing Levels
input bool     InpBrokenLevels     = false;          // Style Broken Levels
input bool     InpHistoryLevels    = false;          // Keep History Levels
input bool     InpShadow           = true;           // Show Level Shadow
input int      InpShadowWidth      = 6;              // Shadow Line Width
input color    InpUpperColor       = clrBlack;       // Upper Swing Color (▽)
input color    InpLowerColor       = clrBlack;       // Lower Swing Color (△)
input string   InpPrefix           = "GH_BOT_";      // Chart Object Prefix
input int      InpMaxBarsScan      = 3000;           // Max Bars to Seed on Init

//--- Smart Money Concepts (OB, FVG, Strong/Weak) Inputs
input bool     InpShowStrongWeak   = true;           // Show Strong/Weak High & Low
input bool     InpShowOB           = true;           // Show Order Blocks
input int      InpMaxOB            = 5;              // Max Order Blocks Displayed
input int      InpOBLookback       = 12;             // OB Impulse Lookback Bars
input color    InpBullOBColor      = clrLimeGreen;   // Bullish OB Color
input color    InpBearOBColor      = clrLightCoral;  // Bearish OB Color (Light Red)

input bool     InpShowFVG          = true;           // Show Fair Value Gaps
input int      InpMaxFVG           = 10;             // Max FVGs Displayed
input int      InpFVGExtendBars    = 8;              // FVG Right Extension (Bars)
input color    InpBullFVGColor     = clrLightBlue;   // Bullish FVG Color
input color    InpBearFVGColor     = C'216,180,248'; // Bearish FVG Color (Light Purple)

//--- MTF HUD Inputs (Bottom-Left Unshaded, White-Chart Contrast)
input bool     InpShowMTFHUD       = true;           // Show Bias & Market Structure HUD
input int      InpHudX             = 16;             // HUD Left X Distance
input int      InpHudY             = 24;             // HUD Bottom Y Distance

//--- Bot / Execution Inputs (for your upcoming trading logic)
input ulong    InpMagicNumber      = 20261218;       // Magic Number
input double   InpLotSize          = 0.10;           // Default Lot Size
input int      InpSlippagePts      = 20;             // Max Slippage (Points)
input double   InpStopLossPips     = 0.0;            // Stop Loss (Pips, 0 = off)
input double   InpTakeProfitPips   = 0.0;            // Take Profit (Pips, 0 = off)
input bool     InpEnableTrading    = false;          // Enable Order Execution
input bool     InpShowCommentHUD   = true;           // Show Fallback Chart Comment

//--- SMC Data Structures
struct SmcZone
{
   datetime time1;
   datetime time2;
   double   top;
   double   bottom;
   int      bias;            // 1 = bullish, -1 = bearish
   string   obj_name;
   datetime last_test_bar;   // tracks per-bar log throttling when tested
};

struct TfStructure
{
   string   tf_label;
   string   direction;
   string   context;
   string   close_in;
   color    dir_color;
};

//--- Trading & Overlay State
CTrade   g_trade;
SmcZone  g_obs[];
SmcZone  g_fvgs[];

datetime g_last_bar_time   = 0;
int      g_last_calc_bars  = 0;

datetime g_index_h         = 0;
datetime g_index_l         = 0;
double   g_last_h_price    = 0.0;
double   g_last_l_price    = 0.0;
datetime g_last_h_time     = 0;
datetime g_last_l_time     = 0;

//--- Log deduplication state
datetime g_last_sweep_h_bar = 0;
datetime g_last_sweep_l_bar = 0;
datetime g_last_signal_bar  = 0;
bool     g_is_live_logging  = false;

// Trailing extremes for Strong/Weak High & Low
double   g_trailing_top    = 0.0;
double   g_trailing_bot    = 0.0;
datetime g_trailing_top_t  = 0;
datetime g_trailing_bot_t  = 0;
bool     g_trailing_init   = false;

int      g_trend           = -1; // -1 = na, 0 = bearish, 1 = bullish
int      g_prev_trend      = -1;

string   g_line_h          = "";
string   g_line_h1         = "";
string   g_line_l          = "";
string   g_line_l1         = "";
string   g_line_z          = "";
string   g_line_up         = "";
string   g_line_dn         = "";
string   g_line_strong_h   = "";
string   g_line_strong_l   = "";
string   g_lbl_strong_h    = "";
string   g_lbl_strong_l    = "";
string   g_lbl_h           = "";
string   g_lbl_l           = "";
string   g_hud_title       = "";
string   g_hud_arrow       = "";
string   g_hud_smc         = "";

string   g_mtf_cells[];

int      g_obj_seq         = 0;
double   g_prev_low        = 0.0;
double   g_prev_high       = 0.0;
bool     g_has_prev_bar    = false;

//--- Latest SMC levels exposed to RunTradingLogic()
double   g_last_bull_ob_top     = 0.0;
double   g_last_bull_ob_bottom  = 0.0;
double   g_last_bear_ob_top     = 0.0;
double   g_last_bear_ob_bottom  = 0.0;
double   g_last_bull_fvg_top    = 0.0;
double   g_last_bull_fvg_bottom = 0.0;
double   g_last_bear_fvg_top    = 0.0;
double   g_last_bear_fvg_bottom = 0.0;

//+------------------------------------------------------------------+
//| Unique object name                                               |
//+------------------------------------------------------------------+
string MakeName(const string tag)
{
   g_obj_seq++;
   return InpPrefix + tag + "_" + IntegerToString(g_obj_seq);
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
                datetime t, double price, const string text, color clr)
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
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT);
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
//| Reset swing, SMC, and HUD state                                  |
//+------------------------------------------------------------------+
void ResetOverlayState()
{
   ObjectsDeleteAll(0, InpPrefix);
   ArrayResize(g_obs, 0);
   ArrayResize(g_fvgs, 0);
   ArrayResize(g_mtf_cells, 0);

   g_index_h          = 0;
   g_index_l          = 0;
   g_last_h_price     = 0.0;
   g_last_l_price     = 0.0;
   g_last_h_time      = 0;
   g_last_l_time      = 0;
   g_last_sweep_h_bar = 0;
   g_last_sweep_l_bar = 0;
   g_last_signal_bar  = 0;
   g_trailing_top     = 0.0;
   g_trailing_bot     = 0.0;
   g_trailing_top_t   = 0;
   g_trailing_bot_t   = 0;
   g_trailing_init    = false;
   g_trend            = -1;
   g_prev_trend       = -1;
   g_line_h           = "";
   g_line_h1          = "";
   g_line_l           = "";
   g_line_l1          = "";
   g_line_z           = "";
   g_line_up          = "";
   g_line_dn          = "";
   g_line_strong_h    = "";
   g_line_strong_l    = "";
   g_lbl_strong_h     = "";
   g_lbl_strong_l     = "";
   g_lbl_h            = "";
   g_lbl_l            = "";
   g_hud_title        = "";
   g_hud_arrow        = "";
   g_hud_smc          = "";
   g_has_prev_bar     = false;
   g_last_calc_bars   = 0;

   g_last_bull_ob_top     = 0.0; g_last_bull_ob_bottom  = 0.0;
   g_last_bear_ob_top     = 0.0; g_last_bear_ob_bottom  = 0.0;
   g_last_bull_fvg_top    = 0.0; g_last_bull_fvg_bottom = 0.0;
   g_last_bear_fvg_top    = 0.0; g_last_bear_fvg_bottom = 0.0;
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

//+------------------------------------------------------------------+
//| Evaluate Weekly Bias (Swept High or Low | weekly bias)           |
//+------------------------------------------------------------------+
TfStructure EvaluateWeekly()
{
   TfStructure res;
   res.tf_label  = "Weekly";
   res.direction = "Neutral";
   res.context   = "No sweep | neutral";
   res.close_in  = FormatCandleClose(PERIOD_W1);
   res.dir_color = clrDimGray;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_W1, 0, 6, r);
   if(copied < 3)
      return res;

   bool swept_high = (r[1].high > r[2].high) || (r[0].high > r[1].high);
   bool swept_low  = (r[1].low  < r[2].low)  || (r[0].low  < r[1].low);

   int bias = 0;
   if(r[1].close > r[2].high || (swept_low && r[1].close > r[1].open))
      bias = 1;
   else if(r[1].close < r[2].low || (swept_high && r[1].close < r[1].open))
      bias = -1;
   else
      bias = (r[1].close >= r[1].open) ? 1 : -1;

   string sweep_txt = "No sweep";
   if(swept_high && swept_low)
      sweep_txt = "Swept High & Low";
   else if(swept_high)
      sweep_txt = "Swept High";
   else if(swept_low)
      sweep_txt = "Swept Low";

   res.direction = BiasText(bias);
   res.dir_color = (bias > 0) ? clrForestGreen : (bias < 0 ? clrCrimson : clrDimGray);
   res.context   = sweep_txt + " | " + (bias > 0 ? "bullish bias" : (bias < 0 ? "bearish bias" : "neutral bias"));
   return res;
}

//+------------------------------------------------------------------+
//| Evaluate Daily Bias (close above or below previous day)          |
//+------------------------------------------------------------------+
TfStructure EvaluateDaily()
{
   TfStructure res;
   res.tf_label  = "Daily";
   res.direction = "Neutral";
   res.context   = "Inside prev day";
   res.close_in  = FormatCandleClose(PERIOD_D1);
   res.dir_color = clrDimGray;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_D1, 0, 4, r);
   if(copied < 3)
      return res;

   double prev_high = r[2].high;
   double prev_low  = r[2].low;
   double c1_close  = r[1].close;

   if(c1_close > prev_high)
   {
      res.direction = "Bullish";
      res.dir_color = clrForestGreen;
      res.context   = "close above prev day";
   }
   else if(c1_close < prev_low)
   {
      res.direction = "Bearish";
      res.dir_color = clrCrimson;
      res.context   = "close below prev day";
   }
   else
   {
      double mid = 0.5 * (prev_high + prev_low);
      bool bull = (c1_close >= mid);
      res.direction = bull ? "Bullish" : "Bearish";
      res.dir_color = bull ? clrForestGreen : clrCrimson;
      res.context   = bull ? "above prev mid" : "below prev mid";
   }
   return res;
}

//+------------------------------------------------------------------+
//| Evaluate H4 (Accumulating, manipulating, or distributing)        |
//+------------------------------------------------------------------+
TfStructure EvaluateH4(int &out_bias)
{
   TfStructure res;
   res.tf_label  = "H4";
   res.direction = "Neutral";
   res.context   = "Accumulating";
   res.close_in  = FormatCandleClose(PERIOD_H4);
   res.dir_color = clrDimGray;
   out_bias = 0;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_H4, 0, 12, r);
   if(copied < 5)
      return res;

   double range_high = r[3].high;
   double range_low  = r[3].low;
   for(int k = 4; k < MathMin(copied, 10); k++)
   {
      if(r[k].high > range_high) range_high = r[k].high;
      if(r[k].low  < range_low)  range_low  = r[k].low;
   }

   bool swept_h = (r[2].high > range_high || r[1].high > range_high);
   bool swept_l = (r[2].low  < range_low  || r[1].low  < range_low);
   bool broke_h = (r[1].close > range_high || r[0].close > range_high);
   bool broke_l = (r[1].close < range_low  || r[0].close < range_low);

   if(broke_h)
   {
      out_bias = 1;
      res.direction = "Bullish";
      res.dir_color = clrForestGreen;
      res.context   = "Distributing";
   }
   else if(broke_l)
   {
      out_bias = -1;
      res.direction = "Bearish";
      res.dir_color = clrCrimson;
      res.context   = "Distributing";
   }
   else if(swept_h || swept_l)
   {
      out_bias = swept_l ? 1 : -1;
      res.direction = (out_bias > 0) ? "Bullish" : "Bearish";
      res.dir_color = (out_bias > 0) ? clrForestGreen : clrCrimson;
      res.context   = "Manipulating";
   }
   else
   {
      out_bias = GetLastSwingShift(PERIOD_H4, 30);
      res.direction = BiasText(out_bias);
      res.dir_color = (out_bias > 0) ? clrForestGreen : (out_bias < 0 ? clrCrimson : clrDimGray);
      res.context   = "Accumulating";
   }
   return res;
}

//+------------------------------------------------------------------+
//| Evaluate M15 (Aligned with H4 or not)                            |
//+------------------------------------------------------------------+
TfStructure EvaluateM15(const int h4_bias, int &out_bias)
{
   TfStructure res;
   res.tf_label  = "M15";
   res.direction = "Neutral";
   res.context   = "Not aligned with H4";
   res.close_in  = FormatCandleClose(PERIOD_M15);
   res.dir_color = clrDimGray;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_M15, 0, 12, r);
   if(copied < 4)
   {
      out_bias = 0;
      return res;
   }

   int shift = GetLastSwingShift(PERIOD_M15, 36);
   if(shift == 0)
      shift = (r[1].close >= r[3].close) ? 1 : -1;
   out_bias = shift;

   bool aligned = (h4_bias != 0 && shift == h4_bias);
   res.direction = BiasText(shift);
   res.dir_color = (shift > 0) ? clrForestGreen : clrCrimson;
   res.context   = aligned ? "Aligned with H4" : "Not aligned with H4";
   return res;
}

//+------------------------------------------------------------------+
//| Evaluate M5 (Aligned with M1 or not)                             |
//+------------------------------------------------------------------+
TfStructure EvaluateM5(const int m1_bias)
{
   TfStructure res;
   res.tf_label  = "M5";
   res.direction = "Neutral";
   res.context   = "Not aligned with M1";
   res.close_in  = FormatCandleClose(PERIOD_M5);
   res.dir_color = clrDimGray;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_M5, 0, 20, r);
   if(copied < 6)
      return res;

   int shift = GetLastSwingShift(PERIOD_M5, 20);
   if(shift == 0)
      shift = (r[1].close >= r[2].close) ? 1 : -1;

   bool aligned = (m1_bias != 0 && shift == m1_bias);
   res.direction = BiasText(shift);
   res.dir_color = (shift > 0) ? clrForestGreen : clrCrimson;
   res.context   = aligned ? "Aligned with M1" : "Not aligned with M1";
   return res;
}

//+------------------------------------------------------------------+
//| Evaluate M1 (confirmed shift | aligned with M15)                 |
//+------------------------------------------------------------------+
TfStructure EvaluateM1(const int m15_bias, int &out_bias)
{
   TfStructure res;
   res.tf_label  = "M1";
   res.direction = "Neutral";
   res.context   = "No shift | not aligned with M15";
   res.close_in  = FormatCandleClose(PERIOD_M1);
   res.dir_color = clrDimGray;
   out_bias = 0;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int copied = CopyRates(_Symbol, PERIOD_M1, 0, 20, r);
   if(copied < 6)
      return res;

   int shift = GetLastSwingShift(PERIOD_M1, 20);
   bool confirmed = (shift != 0) &&
                    ((shift > 0 && r[1].close > r[2].high) || (shift < 0 && r[1].close < r[2].low));

   if(shift == 0)
      shift = (r[1].close >= r[2].close) ? 1 : -1;
   out_bias = shift;

   bool aligned = (m15_bias != 0 && shift == m15_bias);
   res.direction = BiasText(shift);
   res.dir_color = (shift > 0) ? clrForestGreen : clrCrimson;
   res.context   = (confirmed ? "Confirmed shift" : "Unconfirmed shift") +
                   " | " + (aligned ? "aligned with M15" : "not aligned with M15");
   return res;
}

//+------------------------------------------------------------------+
//| Helper: write unshaded bottom-left table row (dark text for white) |
//+------------------------------------------------------------------+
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

//+------------------------------------------------------------------+
//| Draw Bottom-Left Unshaded HUD (high contrast on white chart)     |
//+------------------------------------------------------------------+
void UpdateMtfHud()
{
   if(!InpShowMTFHUD)
   {
      for(int i = 0; i < ArraySize(g_mtf_cells); i++)
         DeleteObj(g_mtf_cells[i]);
      ArrayResize(g_mtf_cells, 0);
      return;
   }

   int h4_bias = 0, m15_bias = 0, m1_bias = 0;
   TfStructure bias_w1 = EvaluateWeekly();
   TfStructure bias_d1 = EvaluateDaily();
   TfStructure ms_h4   = EvaluateH4(h4_bias);
   TfStructure ms_m15  = EvaluateM15(h4_bias, m15_bias);
   TfStructure ms_m1   = EvaluateM1(m15_bias, m1_bias);
   TfStructure ms_m5   = EvaluateM5(m1_bias);

   int x0 = InpHudX;
   int r  = InpHudY;

   // Build rows from bottom up inside bottom-left corner (no background/shade boxes)
   SetMtfRow(5, x0, r, ms_m1.tf_label,   ms_m1.direction,   ms_m1.dir_color,   ms_m1.context,   ms_m1.close_in);
   r += 20;
   SetMtfRow(4, x0, r, ms_m5.tf_label,   ms_m5.direction,   ms_m5.dir_color,   ms_m5.context,   ms_m5.close_in);
   r += 20;
   SetMtfRow(3, x0, r, ms_m15.tf_label,  ms_m15.direction,  ms_m15.dir_color,  ms_m15.context,  ms_m15.close_in);
   r += 20;
   SetMtfRow(2, x0, r, ms_h4.tf_label,   ms_h4.direction,   ms_h4.dir_color,   ms_h4.context,   ms_h4.close_in);
   r += 22;

   int hdr_idx = 24;
   if(ArraySize(g_mtf_cells) < hdr_idx + 10)
      ArrayResize(g_mtf_cells, hdr_idx + 10);

   SetCornerLabel(g_mtf_cells[hdr_idx + 0], "MS_H",  x0,       r + 16, "Market structure", clrNavy,  9, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 1], "MS_TF", x0,       r,      "TF",               clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 2], "MS_DR", x0 + 72,  r,      "Direction",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 3], "MS_CX", x0 + 146, r,      "Context",          clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 4], "MS_CL", x0 + 385, r,      "Closes In",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   r += 38;

   SetMtfRow(1, x0, r, bias_d1.tf_label, bias_d1.direction, bias_d1.dir_color, bias_d1.context, bias_d1.close_in);
   r += 20;
   SetMtfRow(0, x0, r, bias_w1.tf_label, bias_w1.direction, bias_w1.dir_color, bias_w1.context, bias_w1.close_in);
   r += 22;

   SetCornerLabel(g_mtf_cells[hdr_idx + 5], "BD_H",  x0,       r + 16, "Bias Direction", clrNavy,  9, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 6], "BD_TF", x0,       r,      "TF",             clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 7], "BD_DR", x0 + 72,  r,      "Direction",      clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 8], "BD_CX", x0 + 146, r,      "Context",        clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
   SetCornerLabel(g_mtf_cells[hdr_idx + 9], "BD_CL", x0 + 385, r,      "Closes In",      clrBlack, 8, "Arial Bold", CORNER_LEFT_LOWER, ANCHOR_LEFT_LOWER);
}

//+------------------------------------------------------------------+
//| Store Order Block (front-inserted, capped at 100)                |
//+------------------------------------------------------------------+
void PushOrderBlock(const datetime t1, const datetime t2, const double top, const double bottom, const int bias)
{
   int n = ArraySize(g_obs);
   if(n >= 100)
   {
      DeleteObj(g_obs[n - 1].obj_name);
      ArrayResize(g_obs, n - 1);
      n--;
   }

   ArrayResize(g_obs, n + 1);
   for(int i = n; i > 0; i--)
      g_obs[i] = g_obs[i - 1];

   g_obs[0].time1         = t1;
   g_obs[0].time2         = t2;
   g_obs[0].top           = MathMax(top, bottom);
   g_obs[0].bottom        = MathMin(top, bottom);
   g_obs[0].bias          = bias;
   g_obs[0].obj_name      = "";
   g_obs[0].last_test_bar = 0;

   if(bias > 0)
   {
      g_last_bull_ob_top    = g_obs[0].top;
      g_last_bull_ob_bottom = g_obs[0].bottom;
   }
   else
   {
      g_last_bear_ob_top    = g_obs[0].top;
      g_last_bear_ob_bottom = g_obs[0].bottom;
   }
}

//+------------------------------------------------------------------+
//| Store Fair Value Gap (front-inserted, capped at 100)             |
//+------------------------------------------------------------------+
void PushFVG(const datetime t1, const datetime t2, const double top, const double bottom, const int bias)
{
   int n = ArraySize(g_fvgs);
   if(n >= 100)
   {
      DeleteObj(g_fvgs[n - 1].obj_name);
      ArrayResize(g_fvgs, n - 1);
      n--;
   }

   ArrayResize(g_fvgs, n + 1);
   for(int i = n; i > 0; i--)
      g_fvgs[i] = g_fvgs[i - 1];

   g_fvgs[0].time1         = t1;
   g_fvgs[0].time2         = t2;
   g_fvgs[0].top           = MathMax(top, bottom);
   g_fvgs[0].bottom        = MathMin(top, bottom);
   g_fvgs[0].bias          = bias;
   g_fvgs[0].obj_name      = "";
   g_fvgs[0].last_test_bar = 0;

   if(bias > 0)
   {
      g_last_bull_fvg_top    = g_fvgs[0].top;
      g_last_bull_fvg_bottom = g_fvgs[0].bottom;
   }
   else
   {
      g_last_bear_fvg_top    = g_fvgs[0].top;
      g_last_bear_fvg_bottom = g_fvgs[0].bottom;
   }
}

//+------------------------------------------------------------------+
//| Mitigate & redraw Order Blocks and FVGs                          |
//+------------------------------------------------------------------+
void UpdateSmcZones(const MqlRates &rates[], const int copied)
{
   datetime last_time = rates[copied - 1].time;
   datetime bar_sec   = (copied >= 2) ? (rates[copied - 1].time - rates[copied - 2].time) : (datetime)PeriodSeconds(_Period);
   if(bar_sec <= 0)
      bar_sec = 60;

   double cur_high = rates[copied - 1].high;
   double cur_low  = rates[copied - 1].low;

   for(int i = ArraySize(g_obs) - 1; i >= 0; i--)
   {
      bool mitigated = (g_obs[i].bias < 0 && cur_high > g_obs[i].top) ||
                       (g_obs[i].bias > 0 && cur_low  < g_obs[i].bottom);
      if(mitigated)
      {
         if(g_is_live_logging)
         {
            PrintFormat("[OB BROKEN] %s %s OB broken | Range: %.*f - %.*f | Price H:%.*f L:%.*f",
                        _Symbol, (g_obs[i].bias > 0 ? "Bullish" : "Bearish"),
                        _Digits, g_obs[i].bottom, _Digits, g_obs[i].top,
                        _Digits, cur_high, _Digits, cur_low);
         }

         DeleteObj(g_obs[i].obj_name);
         for(int j = i; j < ArraySize(g_obs) - 1; j++)
            g_obs[j] = g_obs[j + 1];
         ArrayResize(g_obs, ArraySize(g_obs) - 1);
      }
      else if(g_is_live_logging)
      {
         bool tested = (cur_low <= g_obs[i].top && cur_high >= g_obs[i].bottom);
         if(tested && g_obs[i].last_test_bar != last_time)
         {
            g_obs[i].last_test_bar = last_time;
            PrintFormat("[OB TESTED] %s %s OB being tested | Range: %.*f - %.*f | Bar: %s",
                        _Symbol, (g_obs[i].bias > 0 ? "Bullish" : "Bearish"),
                        _Digits, g_obs[i].bottom, _Digits, g_obs[i].top,
                        TimeToString(last_time, TIME_DATE | TIME_MINUTES));
         }
      }
   }

   for(int i = 0; i < ArraySize(g_obs); i++)
   {
      if(!InpShowOB || i >= InpMaxOB)
      {
         DeleteObj(g_obs[i].obj_name);
         continue;
      }
      color clr = (g_obs[i].bias > 0) ? InpBullOBColor : InpBearOBColor;
      SetZoneRect(g_obs[i].obj_name, "OB", g_obs[i].time1, g_obs[i].top, last_time + bar_sec * 2, g_obs[i].bottom, clr);
   }

   for(int i = ArraySize(g_fvgs) - 1; i >= 0; i--)
   {
      bool mitigated = (g_fvgs[i].bias > 0 && cur_low  < g_fvgs[i].bottom) ||
                       (g_fvgs[i].bias < 0 && cur_high > g_fvgs[i].top);
      if(mitigated)
      {
         DeleteObj(g_fvgs[i].obj_name);
         for(int j = i; j < ArraySize(g_fvgs) - 1; j++)
            g_fvgs[j] = g_fvgs[j + 1];
         ArrayResize(g_fvgs, ArraySize(g_fvgs) - 1);
      }
      else if(g_is_live_logging)
      {
         bool tested = (cur_low <= g_fvgs[i].top && cur_high >= g_fvgs[i].bottom);
         if(tested && g_fvgs[i].last_test_bar != last_time)
         {
            g_fvgs[i].last_test_bar = last_time;
            PrintFormat("[FVG TESTED] %s %s FVG being tested | Range: %.*f - %.*f | Bar: %s",
                        _Symbol, (g_fvgs[i].bias > 0 ? "Bullish" : "Bearish"),
                        _Digits, g_fvgs[i].bottom, _Digits, g_fvgs[i].top,
                        TimeToString(last_time, TIME_DATE | TIME_MINUTES));
         }
      }
   }

   for(int i = 0; i < ArraySize(g_fvgs); i++)
   {
      if(!InpShowFVG || i >= InpMaxFVG)
      {
         DeleteObj(g_fvgs[i].obj_name);
         continue;
      }
      color clr = (g_fvgs[i].bias > 0) ? InpBullFVGColor : InpBearFVGColor;
      datetime ext_t = MathMax(g_fvgs[i].time2, last_time + bar_sec * MathMax(1, InpFVGExtendBars));
      SetZoneRect(g_fvgs[i].obj_name, "FVG", g_fvgs[i].time1, g_fvgs[i].top, ext_t, g_fvgs[i].bottom, clr);
   }

   //--- Suggest BUY or SELL based on recently closed candle around active Order Blocks
   if(g_is_live_logging && copied >= 3)
   {
      MqlRates closed_bar = rates[copied - 2];
      if(closed_bar.time != g_last_signal_bar)
      {
         for(int i = 0; i < ArraySize(g_obs); i++)
         {
            bool touched_ob = (closed_bar.low <= g_obs[i].top && closed_bar.high >= g_obs[i].bottom);
            if(!touched_ob)
               continue;

            if(g_obs[i].bias > 0 && closed_bar.close > g_obs[i].bottom && closed_bar.close > closed_bar.open)
            {
               PrintFormat("[TRADE SUGGESTION] BUY %s | Bullish candle closed (%.*f) around Bullish OB (%.*f - %.*f) | Bar: %s",
                           _Symbol, _Digits, closed_bar.close,
                           _Digits, g_obs[i].bottom, _Digits, g_obs[i].top,
                           TimeToString(closed_bar.time, TIME_DATE | TIME_MINUTES));
               g_last_signal_bar = closed_bar.time;
               break;
            }
            if(g_obs[i].bias < 0 && closed_bar.close < g_obs[i].top && closed_bar.close < closed_bar.open)
            {
               PrintFormat("[TRADE SUGGESTION] SELL %s | Bearish candle closed (%.*f) around Bearish OB (%.*f - %.*f) | Bar: %s",
                           _Symbol, _Digits, closed_bar.close,
                           _Digits, g_obs[i].bottom, _Digits, g_obs[i].top,
                           TimeToString(closed_bar.time, TIME_DATE | TIME_MINUTES));
               g_last_signal_bar = closed_bar.time;
               break;
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Update Swing H/L, Strong/Weak Levels, OB, FVG, and HUDs          |
//+------------------------------------------------------------------+
void UpdateOverlay(const bool full_rebuild)
{
   g_is_live_logging = !full_rebuild;

   MqlRates rates[];
   ArraySetAsSeries(rates, false);

   int available = Bars(_Symbol, _Period);
   int eff_len   = MathMax(5, MathMin(InpSwingLength, MathMax(5, available / 4)));
   if(available < eff_len + 3)
      return;

   int to_copy = MathMin(available, InpMaxBarsScan);
   int copied  = CopyRates(_Symbol, _Period, 0, to_copy, rates);
   if(copied < eff_len + 3)
      return;

   double high_arr[], low_arr[];
   ArrayResize(high_arr, copied);
   ArrayResize(low_arr, copied);
   for(int k = 0; k < copied; k++)
   {
      high_arr[k] = rates[k].high;
      low_arr[k]  = rates[k].low;
   }

   int start = 2;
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
      double upper      = HighestRange(high_arr, i, eff_len);
      double lower      = LowestRange(low_arr, i, eff_len);
      double upper_prev = HighestRange(high_arr, i - 1, eff_len);
      double lower_prev = LowestRange(low_arr, i - 1, eff_len);

      bool upper_trigger = (high_arr[i - 1] == upper_prev) && (high_arr[i] < upper);
      bool lower_trigger = (low_arr[i - 1]  == lower_prev) && (low_arr[i]  > lower);

      if(upper_trigger)
         g_index_h = rates[i - 1].time;
      if(lower_trigger)
         g_index_l = rates[i - 1].time;

      g_prev_trend = g_trend;

      if(high_arr[i] == upper)
         g_trend = 1;
      if(low_arr[i] == lower)
         g_trend = 0;

      if(!g_trailing_init)
      {
         g_trailing_top   = rates[i].high;
         g_trailing_bot   = rates[i].low;
         g_trailing_top_t = rates[i].time;
         g_trailing_bot_t = rates[i].time;
         g_trailing_init  = true;
      }
      else
      {
         if(rates[i].high >= g_trailing_top)
         {
            g_trailing_top   = rates[i].high;
            g_trailing_top_t = rates[i].time;
         }
         if(rates[i].low <= g_trailing_bot)
         {
            g_trailing_bot   = rates[i].low;
            g_trailing_bot_t = rates[i].time;
         }
      }

      if(g_trend == 0 && g_prev_trend == 1)
      {
         if(!InpHistoryLevels)
         {
            DeleteObj(g_line_h);
            DeleteObj(g_line_h1);
         }

         datetime x1 = (g_index_h > 0) ? g_index_h : rates[i - 1].time;
         g_last_h_time  = x1;
         g_last_h_price = upper;

         if(g_is_live_logging)
         {
            PrintFormat("[SWING CREATED] %s Swing HIGH at %.*f | Time: %s",
                        _Symbol, _Digits, upper, TimeToString(x1, TIME_DATE | TIME_MINUTES));
         }

         if(InpLevels)
         {
            string tmp = "";
            SetTrendLine(tmp, "LH", x1, upper, rates[i].time, upper, InpUpperColor, STYLE_SOLID, 2);
            g_line_h = tmp;

            if(InpShadow)
            {
               string tmp_s = "";
               SetTrendLine(tmp_s, "LHS", x1, upper, rates[i].time, upper, InpUpperColor, STYLE_SOLID, InpShadowWidth, true);
               g_line_h1 = tmp_s;
            }
         }

         if(g_last_l_time > 0)
         {
            string tmp_z = "";
            SetTrendLine(tmp_z, "LZ", g_last_l_time, g_last_l_price, x1, upper, InpLowerColor, STYLE_DASH, 1);
            g_line_z = tmp_z;
         }

         int lb_start = MathMax(0, i - InpOBLookback);
         int ob_idx = lb_start;
         for(int k = lb_start + 1; k <= i; k++)
            if(rates[k].high > rates[ob_idx].high)
               ob_idx = k;
         PushOrderBlock(rates[ob_idx].time, rates[i].time, rates[ob_idx].high, rates[ob_idx].low, -1);
      }

      if(g_trend == 1 && g_prev_trend == 0)
      {
         if(!InpHistoryLevels)
         {
            DeleteObj(g_line_l);
            DeleteObj(g_line_l1);
         }

         datetime x1 = (g_index_l > 0) ? g_index_l : rates[i - 1].time;
         g_last_l_time  = x1;
         g_last_l_price = lower;

         if(g_is_live_logging)
         {
            PrintFormat("[SWING CREATED] %s Swing LOW at %.*f | Time: %s",
                        _Symbol, _Digits, lower, TimeToString(x1, TIME_DATE | TIME_MINUTES));
         }

         if(InpLevels)
         {
            string tmp = "";
            SetTrendLine(tmp, "LL", x1, lower, rates[i].time, lower, InpLowerColor, STYLE_SOLID, 2);
            g_line_l = tmp;

            if(InpShadow)
            {
               string tmp_s = "";
               SetTrendLine(tmp_s, "LLS", x1, lower, rates[i].time, lower, InpLowerColor, STYLE_SOLID, InpShadowWidth, true);
               g_line_l1 = tmp_s;
            }
         }

         if(g_last_h_time > 0)
         {
            string tmp_z = "";
            SetTrendLine(tmp_z, "HZ", g_last_h_time, g_last_h_price, x1, lower, InpUpperColor, STYLE_DASH, 1);
            g_line_z = tmp_z;
         }

         int lb_start = MathMax(0, i - InpOBLookback);
         int ob_idx = lb_start;
         for(int k = lb_start + 1; k <= i; k++)
            if(rates[k].low < rates[ob_idx].low)
               ob_idx = k;
         PushOrderBlock(rates[ob_idx].time, rates[i].time, rates[ob_idx].high, rates[ob_idx].low, 1);
      }

      if(i >= 2)
      {
         double c0_low   = rates[i].low;
         double c0_high  = rates[i].high;
         double c1_open  = rates[i - 1].open;
         double c1_close = rates[i - 1].close;
         double c2_high  = rates[i - 2].high;
         double c2_low   = rates[i - 2].low;

         if(c0_low > c2_high && c1_close > c2_high && c1_close > c1_open)
            PushFVG(rates[i - 1].time, rates[i].time, c0_low, c2_high, 1);

         if(c0_high < c2_low && c1_close < c2_low && c1_close < c1_open)
            PushFVG(rates[i - 1].time, rates[i].time, c2_low, c0_high, -1);
      }

      if(g_line_l != "" && ObjectFind(0, g_line_l) >= 0)
      {
         ObjectSetInteger(0, g_line_l, OBJPROP_TIME, 1, rates[i].time);
         if(g_line_l1 != "" && ObjectFind(0, g_line_l1) >= 0)
            ObjectSetInteger(0, g_line_l1, OBJPROP_TIME, 1, rates[i].time);
      }
      if(g_line_h != "" && ObjectFind(0, g_line_h) >= 0)
      {
         ObjectSetInteger(0, g_line_h, OBJPROP_TIME, 1, rates[i].time);
         if(g_line_h1 != "" && ObjectFind(0, g_line_h1) >= 0)
            ObjectSetInteger(0, g_line_h1, OBJPROP_TIME, 1, rates[i].time);
      }

      if(g_has_prev_bar && InpBrokenLevels && (g_trend == g_prev_trend))
      {
         if(g_last_h_price > 0.0 && g_prev_low <= g_last_h_price && low_arr[i] > g_last_h_price)
         {
            if(g_line_h != "" && ObjectFind(0, g_line_h) >= 0)
            {
               ObjectSetInteger(0, g_line_h, OBJPROP_STYLE, STYLE_DASH);
               ObjectSetInteger(0, g_line_h, OBJPROP_WIDTH, 1);
            }
         }
         if(g_last_l_price > 0.0 && g_prev_high >= g_last_l_price && high_arr[i] < g_last_l_price)
         {
            if(g_line_l != "" && ObjectFind(0, g_line_l) >= 0)
            {
               ObjectSetInteger(0, g_line_l, OBJPROP_STYLE, STYLE_DASH);
               ObjectSetInteger(0, g_line_l, OBJPROP_WIDTH, 1);
            }
         }
      }

      //--- Log Liquidity Sweeps on live bar
      if(g_is_live_logging && i == copied - 1)
      {
         if(g_last_h_price > 0.0 && high_arr[i] > g_last_h_price && g_last_sweep_h_bar != rates[i].time)
         {
            g_last_sweep_h_bar = rates[i].time;
            PrintFormat("[LIQUIDITY SWEPT] %s Buy-Side Liquidity swept above Swing HIGH %.*f | Bar High: %.*f | Time: %s",
                        _Symbol, _Digits, g_last_h_price, _Digits, high_arr[i],
                        TimeToString(rates[i].time, TIME_DATE | TIME_MINUTES));
         }
         if(g_last_l_price > 0.0 && low_arr[i] < g_last_l_price && g_last_sweep_l_bar != rates[i].time)
         {
            g_last_sweep_l_bar = rates[i].time;
            PrintFormat("[LIQUIDITY SWEPT] %s Sell-Side Liquidity swept below Swing LOW %.*f | Bar Low: %.*f | Time: %s",
                        _Symbol, _Digits, g_last_l_price, _Digits, low_arr[i],
                        TimeToString(rates[i].time, TIME_DATE | TIME_MINUTES));
         }
      }

      g_prev_low     = low_arr[i];
      g_prev_high    = high_arr[i];
      g_has_prev_bar = true;
   }

   UpdateSmcZones(rates, copied);

   int last = copied - 1;
   datetime bar_sec = (copied >= 2) ? (rates[last].time - rates[last - 1].time) : (datetime)PeriodSeconds(_Period);
   if(bar_sec <= 0)
      bar_sec = 60;
   datetime right_ext = rates[last].time + bar_sec * 12;

   DeleteObj(g_line_up);
   DeleteObj(g_line_dn);

   if(g_trend == g_prev_trend)
   {
      if(g_trend == 1 && g_last_l_time > 0 && g_index_h > 0)
         SetTrendLine(g_line_up, "LEG_UP", g_last_l_time, g_last_l_price, g_index_h, HighestRange(high_arr, last, eff_len), InpLowerColor, STYLE_DASH, 1);
      if(g_trend == 0 && g_last_h_time > 0 && g_index_l > 0)
         SetTrendLine(g_line_dn, "LEG_DN", g_last_h_time, g_last_h_price, g_index_l, LowestRange(low_arr, last, eff_len), InpUpperColor, STYLE_DASH, 1);
   }

   if(InpShowStrongWeak && g_trailing_init)
   {
      bool is_bull_pair = (g_trend == 1);
      string top_tag    = is_bull_pair ? "Weak High"  : "Strong High";
      string bot_tag    = is_bull_pair ? "Strong Low" : "Weak Low";

      SetTrendLine(g_line_strong_h, "SW_H", g_trailing_top_t, g_trailing_top, right_ext, g_trailing_top, InpUpperColor, STYLE_DOT, 1);
      SetTrendLine(g_line_strong_l, "SW_L", g_trailing_bot_t, g_trailing_bot, right_ext, g_trailing_bot, InpLowerColor, STYLE_DOT, 1);
      SetTextTag(g_lbl_strong_h, "SW_HT", right_ext, g_trailing_top, top_tag, InpUpperColor);
      SetTextTag(g_lbl_strong_l, "SW_LT", right_ext, g_trailing_bot, bot_tag, InpLowerColor);
   }
   else
   {
      DeleteObj(g_line_strong_h);
      DeleteObj(g_line_strong_l);
      DeleteObj(g_lbl_strong_h);
      DeleteObj(g_lbl_strong_l);
   }

   //--- Existing Swing/HUD labels (upper-right)
   color fg = (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND);

   if(InpLevels && g_last_h_price > 0.0)
      SetCornerLabel(g_lbl_h, "LBL_H", 16, 42, "Swing H  " + DoubleToString(g_last_h_price, _Digits), fg, 9, "Arial", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);

   if(InpLevels && g_last_l_price > 0.0)
      SetCornerLabel(g_lbl_l, "LBL_L", 16, 62, "Swing L  " + DoubleToString(g_last_l_price, _Digits), fg, 9, "Arial", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);

   bool is_up = (g_trend == 1);
   SetCornerLabel(g_hud_title, "HUD_T", 42, 14, "Swing Direction: ", fg, 9, "Arial", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);
   SetCornerLabel(g_hud_arrow, "HUD_A", 16, 12, is_up ? "⬈" : "⬊", is_up ? InpLowerColor : InpUpperColor, 14, "Arial", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);

   string smc_info = "OB: " + IntegerToString(ArraySize(g_obs)) + " | FVG: " + IntegerToString(ArraySize(g_fvgs));
   SetCornerLabel(g_hud_smc, "HUD_SMC", 16, 82, smc_info, fg, 8, "Arial", CORNER_RIGHT_UPPER, ANCHOR_RIGHT_UPPER);

   //--- Bottom-left unshaded MTF HUD
   UpdateMtfHud();

   if(InpShowCommentHUD)
   {
      Comment("GoodHabits_Bot | Bars: ", available, "/", copied,
              " (len=", eff_len, ") | Trend: ", (g_trend == 1 ? "BULL" : (g_trend == 0 ? "BEAR" : "NONE")),
              " | OB: ", ArraySize(g_obs), " | FVG: ", ArraySize(g_fvgs),
              " | Trading: ", (InpEnableTrading ? "ON" : "OFF"));
   }

   g_last_calc_bars = copied;
   ChartRedraw(0);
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

double PipSize()
{
   double point = _Point;
   if(_Digits == 3 || _Digits == 5)
      return point * 10.0;
   return point;
}

bool ExecuteBuy(const string comment = "GH_BOT_BUY")
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
      return false;

   double sl = 0.0, tp = 0.0;
   if(InpStopLossPips > 0.0)
      sl = NormalizeDouble(tick.ask - InpStopLossPips * PipSize(), _Digits);
   if(InpTakeProfitPips > 0.0)
      tp = NormalizeDouble(tick.ask + InpTakeProfitPips * PipSize(), _Digits);

   return g_trade.Buy(InpLotSize, _Symbol, tick.ask, sl, tp, comment);
}

bool ExecuteSell(const string comment = "GH_BOT_SELL")
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
      return false;

   double sl = 0.0, tp = 0.0;
   if(InpStopLossPips > 0.0)
      sl = NormalizeDouble(tick.bid + InpStopLossPips * PipSize(), _Digits);
   if(InpTakeProfitPips > 0.0)
      tp = NormalizeDouble(tick.bid - InpTakeProfitPips * PipSize(), _Digits);

   return g_trade.Sell(InpLotSize, _Symbol, tick.bid, sl, tp, comment);
}

//+------------------------------------------------------------------+
//| Placeholder hook: replace with your custom trading logic         |
//+------------------------------------------------------------------+
void RunTradingLogic(const bool is_new_bar)
{
   if(!InpEnableTrading || !is_new_bar)
      return;
}

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFilling(ORDER_FILLING_FOK);

   EventSetTimer(1);
   UpdateOverlay(true);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
   ObjectsDeleteAll(0, InpPrefix);
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Timer handler so overlays draw even when market ticks pause       |
//+------------------------------------------------------------------+
void OnTimer()
{
   if(g_last_calc_bars == 0)
      UpdateOverlay(true);
   else
      UpdateMtfHud();
}

//+------------------------------------------------------------------+
//| Expert tick handler                                              |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime current_bar_time = iTime(_Symbol, _Period, 0);
   bool is_new_bar = (current_bar_time != 0 && current_bar_time != g_last_bar_time);

   if(is_new_bar)
      g_last_bar_time = current_bar_time;

   UpdateOverlay(false);
   RunTradingLogic(is_new_bar);
}
//+------------------------------------------------------------------+