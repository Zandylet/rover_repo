//+------------------------------------------------------------------+
//|                                            GoodHabits_Bot.mq5    |
//|  MT5 EA: Swing H/L, Strong/Weak, OB, FVG, MTF HUD + Trading      |
//+------------------------------------------------------------------+
#property copyright "Ported for MetaTrader 5"
#property version   "1.30"
#property strict

#include <Trade\Trade.mqh>

//--- Swing / Chart Overlay Inputs
input int      InpSwingLength      = 50;            // Swing Length (lower if testing sparse history)
input bool     InpLevels           = true;          // Show Swing Levels
input bool     InpBrokenLevels     = false;         // Style Broken Levels
input bool     InpHistoryLevels    = false;         // Keep History Levels
input bool     InpShadow           = true;          // Show Level Shadow
input int      InpShadowWidth      = 6;             // Shadow Line Width
input color    InpUpperColor       = clrBlack;      // Upper Swing Color (▽)
input color    InpLowerColor       = clrBlack;      // Lower Swing Color (△)
input string   InpPrefix           = "GH_BOT_";     // Chart Object Prefix
input int      InpMaxBarsScan      = 3000;          // Max Bars to Seed on Init

//--- Smart Money Concepts (OB, FVG, Strong/Weak) Inputs
input bool     InpShowStrongWeak   = true;          // Show Strong/Weak High & Low
input bool     InpShowOB           = true;          // Show Order Blocks
input int      InpMaxOB            = 5;             // Max Order Blocks Displayed
input int      InpOBLookback       = 12;            // OB Impulse Lookback Bars
input color    InpBullOBColor      = clrBlue;         // Bullish OB Color
input color    InpBearOBColor      = clrRed;          // Bearish OB Color

input bool     InpShowFVG          = true;          // Show Fair Value Gaps
input int      InpMaxFVG           = 10;            // Max FVGs Displayed
input int      InpFVGExtendBars    = 8;             // FVG Right Extension (Bars)
input color    InpBullFVGColor     = clrBlue;         // Bullish FVG Color
input color    InpBearFVGColor     = clrPurple;       // Bearish FVG Color

//--- MTF HUD Inputs
input bool     InpShowMTFHUD       = true;          // Show Bias & Market Structure HUD
input int      InpHudX             = 16;            // HUD Right X Distance
input int      InpHudY             = 104;           // HUD Top Y Distance (below existing HUD)
input color    InpHudBgColor       = C'24,27,32';    // HUD Background Color
input color    InpHudBorderColor   = C'70,76,88';    // HUD Border Color

//--- Bot / Execution Inputs (for your upcoming trading logic)
input ulong    InpMagicNumber      = 20261218;      // Magic Number
input double   InpLotSize          = 0.10;          // Default Lot Size
input int      InpSlippagePts      = 20;            // Max Slippage (Points)
input double   InpStopLossPips     = 0.0;           // Stop Loss (Pips, 0 = off)
input double   InpTakeProfitPips   = 0.0;           // Take Profit (Pips, 0 = off)
input bool     InpEnableTrading    = false;         // Enable Order Execution
input bool     InpShowCommentHUD   = true;          // Show Fallback Chart Comment

//--- SMC Data Structures
struct SmcZone
{
   datetime time1;
   datetime time2;
   double   top;
   double   bottom;
   int      bias;     // 1 = bullish, -1 = bearish
   string   obj_name;
};

struct TfStructure
{
   string   tf_label;
   string   direction;
   string   context;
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

string   g_mtf_panel       = "";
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
//| Create or update upper-right HUD label                           |
//+------------------------------------------------------------------+
void SetCornerLabel(string &name, const string tag,
                    int x_dist, int y_dist, const string text,
                    color clr, int font_size = 9, const string font_name = "Arial")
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

   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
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
//| Create or update HUD background panel                            |
//+------------------------------------------------------------------+
void SetPanelRect(string &name, const string tag,
                  int x_dist, int y_dist, int width, int height,
                  color bg_clr, color border_clr)
{
   if(name == "" || ObjectFind(0, name) < 0)
   {
      name = MakeName(tag);
      if(!ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      {
         name = "";
         return;
      }
   }

   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x_dist);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y_dist);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg_clr);
   ObjectSetInteger(0, name, OBJPROP_COLOR, border_clr);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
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
   g_mtf_panel        = "";
   g_has_prev_bar     = false;
   g_last_calc_bars   = 0;

   g_last_bull_ob_top     = 0.0; g_last_bull_ob_bottom  = 0.0;
   g_last_bear_ob_top     = 0.0; g_last_bear_ob_bottom  = 0.0;
   g_last_bull_fvg_top    = 0.0; g_last_bull_fvg_bottom = 0.0;
   g_last_bear_fvg_top    = 0.0; g_last_bear_fvg_bottom = 0.0;
}

//+------------------------------------------------------------------+
//| Evaluate timeframe Direction & Context                           |
//+------------------------------------------------------------------+
TfStructure EvaluateTimeframe(const ENUM_TIMEFRAMES tf, const string label)
{
   TfStructure res;
   res.tf_label  = label;
   res.direction = "Neutral";
   res.context   = "No sweep/close";
   res.dir_color = clrSilver;

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, tf, 0, 24, rates);
   if(copied < 4)
      return res;

   // Prior completed range (bars 2..20)
   double prev_high = rates[2].high;
   double prev_low  = rates[2].low;
   int max_k = MathMin(copied - 1, 20);
   for(int k = 3; k <= max_k; k++)
   {
      if(rates[k].high > prev_high) prev_high = rates[k].high;
      if(rates[k].low  < prev_low)  prev_low  = rates[k].low;
   }

   double c1_high  = rates[1].high;
   double c1_low   = rates[1].low;
   double c1_close = rates[1].close;
   double c0_close = rates[0].close;

   bool swept_high   = (c1_high > prev_high);
   bool swept_low    = (c1_low  < prev_low);
   bool closed_above = (c1_close > prev_high) || (c0_close > prev_high);
   bool closed_below = (c1_close < prev_low)  || (c0_close < prev_low);

   if(closed_above || (swept_high && !swept_low && c1_close >= rates[1].open))
   {
      res.direction = "Bullish";
      res.dir_color = clrLimeGreen;
      res.context   = closed_above ? "prev high taken, closed above" : "prev high taken";
   }
   else if(closed_below || (swept_low && !swept_high && c1_close <= rates[1].open))
   {
      res.direction = "Bearish";
      res.dir_color = clrTomato;
      res.context   = closed_below ? "prev low taken, closed below" : "prev low taken";
   }
   else if(swept_high)
   {
      res.direction = "Bearish";
      res.dir_color = clrTomato;
      res.context   = "prev high taken";
   }
   else if(swept_low)
   {
      res.direction = "Bullish";
      res.dir_color = clrLimeGreen;
      res.context   = "prev low taken";
   }
   else if(c0_close >= prev_high)
   {
      res.direction = "Bullish";
      res.dir_color = clrLimeGreen;
      res.context   = "closed above";
   }
   else if(c0_close <= prev_low)
   {
      res.direction = "Bearish";
      res.dir_color = clrTomato;
      res.context   = "closed below";
   }
   else
   {
      double mid = 0.5 * (prev_high + prev_low);
      if(c0_close >= mid)
      {
         res.direction = "Bullish";
         res.dir_color = clrLimeGreen;
         res.context   = "inside range (above mid)";
      }
      else
      {
         res.direction = "Bearish";
         res.dir_color = clrTomato;
         res.context   = "inside range (below mid)";
      }
   }

   return res;
}

//+------------------------------------------------------------------+
//| Helper to write a table cell into g_mtf_cells[]                  |
//+------------------------------------------------------------------+
void SetMtfCell(const int slot, const int x_dist, const int y_dist,
                const string text, const color clr, const int font_size = 8, const bool bold = false)
{
   if(slot >= ArraySize(g_mtf_cells))
      ArrayResize(g_mtf_cells, slot + 1);

   string font_name = bold ? "Arial Bold" : "Arial";
   SetCornerLabel(g_mtf_cells[slot], "MTF_C" + IntegerToString(slot), x_dist, y_dist, text, clr, font_size, font_name);
}

//+------------------------------------------------------------------+
//| Draw Bias Direction (W1, D1) & Market Structure (H4, M15, M1) HUD|
//+------------------------------------------------------------------+
void UpdateMtfHud()
{
   if(!InpShowMTFHUD)
   {
      DeleteObj(g_mtf_panel);
      for(int i = 0; i < ArraySize(g_mtf_cells); i++)
         DeleteObj(g_mtf_cells[i]);
      ArrayResize(g_mtf_cells, 0);
      return;
   }

   TfStructure bias_w1 = EvaluateTimeframe(PERIOD_W1,  "Weekly");
   TfStructure bias_d1 = EvaluateTimeframe(PERIOD_D1,  "Daily");
   TfStructure ms_h4   = EvaluateTimeframe(PERIOD_H4,  "H4");
   TfStructure ms_m15  = EvaluateTimeframe(PERIOD_M15, "M15");
   TfStructure ms_m1   = EvaluateTimeframe(PERIOD_M1,  "M1");

   const int panel_w = 340;
   const int panel_h = 206;
   int x0 = InpHudX;
   int y0 = InpHudY;

   SetPanelRect(g_mtf_panel, "MTF_BG", x0, y0, panel_w, panel_h, InpHudBgColor, InpHudBorderColor);

   // Column X offsets (measured from right edge)
   int col_tf  = x0 + 275;
   int col_dir = x0 + 195;
   int col_ctx = x0 + 10;

   int slot = 0;
   int r = y0 + 8;

   // Section 1: Bias Direction
   SetMtfCell(slot++, x0 + 12, r, "Bias Direction", clrWhite, 9, true);
   r += 18;
   SetMtfCell(slot++, col_tf,  r, "TF",        clrGold, 8, true);
   SetMtfCell(slot++, col_dir, r, "Direction", clrGold, 8, true);
   SetMtfCell(slot++, col_ctx, r, "Context",   clrGold, 8, true);
   r += 16;

   SetMtfCell(slot++, col_tf,  r, bias_w1.tf_label,  clrWhite,          8, false);
   SetMtfCell(slot++, col_dir, r, bias_w1.direction, bias_w1.dir_color, 8, true);
   SetMtfCell(slot++, col_ctx, r, bias_w1.context,   clrGainsboro,      8, false);
   r += 16;

   SetMtfCell(slot++, col_tf,  r, bias_d1.tf_label,  clrWhite,          8, false);
   SetMtfCell(slot++, col_dir, r, bias_d1.direction, bias_d1.dir_color, 8, true);
   SetMtfCell(slot++, col_ctx, r, bias_d1.context,   clrGainsboro,      8, false);
   r += 24;

   // Section 2: Market Structure
   SetMtfCell(slot++, x0 + 12, r, "Market structure", clrWhite, 9, true);
   r += 18;
   SetMtfCell(slot++, col_tf,  r, "TF",        clrGold, 8, true);
   SetMtfCell(slot++, col_dir, r, "Direction", clrGold, 8, true);
   SetMtfCell(slot++, col_ctx, r, "Context",   clrGold, 8, true);
   r += 16;

   TfStructure ms_rows[3];
   ms_rows[0] = ms_h4;
   ms_rows[1] = ms_m15;
   ms_rows[2] = ms_m1;

   for(int k = 0; k < 3; k++)
   {
      SetMtfCell(slot++, col_tf,  r, ms_rows[k].tf_label,  clrWhite,          8, false);
      SetMtfCell(slot++, col_dir, r, ms_rows[k].direction, ms_rows[k].dir_color, 8, true);
      SetMtfCell(slot++, col_ctx, r, ms_rows[k].context,   clrGainsboro,      8, false);
      r += 16;
   }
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

   g_obs[0].time1    = t1;
   g_obs[0].time2    = t2;
   g_obs[0].top      = MathMax(top, bottom);
   g_obs[0].bottom   = MathMin(top, bottom);
   g_obs[0].bias     = bias;
   g_obs[0].obj_name = "";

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

   g_fvgs[0].time1    = t1;
   g_fvgs[0].time2    = t2;
   g_fvgs[0].top      = MathMax(top, bottom);
   g_fvgs[0].bottom   = MathMin(top, bottom);
   g_fvgs[0].bias     = bias;
   g_fvgs[0].obj_name = "";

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
         DeleteObj(g_obs[i].obj_name);
         for(int j = i; j < ArraySize(g_obs) - 1; j++)
            g_obs[j] = g_obs[j + 1];
         ArrayResize(g_obs, ArraySize(g_obs) - 1);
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
}

//+------------------------------------------------------------------+
//| Update Swing H/L, Strong/Weak Levels, OB, FVG, and HUDs          |
//+------------------------------------------------------------------+
void UpdateOverlay(const bool full_rebuild)
{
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

      // Bearish swing shift + Order Block capture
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

      // Bullish swing shift + Order Block capture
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

      // 3-candle Fair Value Gap detection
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

      // Extend active horizontal swing lines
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

      // Broken levels styling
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

   // Strong High / Weak Low or Strong Low / Weak High pair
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

   //--- Existing HUD (kept intact)
   color fg = (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND);

   if(InpLevels && g_last_h_price > 0.0)
      SetCornerLabel(g_lbl_h, "LBL_H", 16, 42, "Swing H  " + DoubleToString(g_last_h_price, _Digits), fg, 9);

   if(InpLevels && g_last_l_price > 0.0)
      SetCornerLabel(g_lbl_l, "LBL_L", 16, 62, "Swing L  " + DoubleToString(g_last_l_price, _Digits), fg, 9);

   bool is_up = (g_trend == 1);
   SetCornerLabel(g_hud_title, "HUD_T", 42, 14, "Swing Direction: ", fg, 9);
   SetCornerLabel(g_hud_arrow, "HUD_A", 16, 12, is_up ? "⬈" : "⬊", is_up ? InpLowerColor : InpUpperColor, 14);

   string smc_info = "OB: " + IntegerToString(ArraySize(g_obs)) + " | FVG: " + IntegerToString(ArraySize(g_fvgs));
   SetCornerLabel(g_hud_smc, "HUD_SMC", 16, 82, smc_info, fg, 8);

   //--- MTF Bias Direction & Market Structure HUD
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

   EventSetTimer(2);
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
