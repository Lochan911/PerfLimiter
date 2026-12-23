using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Threading;

namespace PerfLimiter
{
    // Three one-minute histories. A missing measurement leaves a gap.
    internal sealed class History : Control
    {
        readonly string title;
        readonly Color ink;
        readonly List<double> samples = new List<double>();
        internal History(string label,Color color)
        {
            title=label;ink=color; DoubleBuffered=true; BackColor=Dashboard.Sheet;
            AccessibleRole=AccessibleRole.StaticText;
        }
        internal void Add(double value)
        {
            samples.Add(value);
            if (samples.Count>60) samples.RemoveAt(0);
            AccessibleName=title+" "+Format(value); Invalidate();
        }
        static string Format(double x) { return x<0 ? "N/A" : Math.Round(x)+"%"; }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g=e.Graphics; float s=Width/152f;
            using (var normal=new Font("Segoe UI",13*s,FontStyle.Regular,GraphicsUnit.Pixel))
            using (var big=new Font("Segoe UI Semibold",25*s,FontStyle.Regular,GraphicsUnit.Pixel))
            using (var brush=new SolidBrush(ink))
            using (var line=new Pen(ink,1.8f*s))
            using (var grid=new Pen(Color.FromArgb(42,255,255,255),1f))
            using (var mute=new SolidBrush(Dashboard.Muted)) {
                g.SmoothingMode=SmoothingMode.AntiAlias;
                g.DrawString(title,normal,mute,10*s,8*s);
                g.DrawString(Format(samples.Count==0 ? -1 : samples[samples.Count-1]),big,brush,9*s,26*s);
                g.DrawLine(grid,12*s,89*s,Width-12*s,89*s);
                PointF? prev=null;
                for(int i=0;i<samples.Count;i++) {
                    if (samples[i]<0) { prev=null; continue; }
                    var p = new PointF((140-(samples.Count-i-1)*128f/59)*s,(89-0.30f*(float)samples[i])*s);
                    if (prev.HasValue) g.DrawLine(line,prev.Value,p);
                    prev=p;
                }
                if(prev.HasValue) g.FillEllipse(brush,prev.Value.X-2*s,prev.Value.Y-2*s,4*s,4*s);
            }
        }
    }

    internal sealed class ActionControl : Button
    {
        protected override void OnPaint(PaintEventArgs e)
        {
            if (Enabled) { base.OnPaint(e); return; }
            e.Graphics.Clear(Dashboard.Sheet);
            TextRenderer.DrawText(e.Graphics,Text,Font,ClientRectangle,Dashboard.Muted,
                TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix);
        }
    }

    internal sealed class Dashboard : Form
    {
        internal static readonly Color Sheet=Color.FromArgb(35,40,48), Muted=Color.FromArgb(185,195,204);
        static readonly Color Amber=Color.FromArgb(255,187,78), Aqua=Color.FromArgb(113,218,199), Paper=Color.FromArgb(244,246,248);
        readonly Monitor monitor=new Monitor();
        readonly Limit limit=new Limit();
        readonly System.Windows.Forms.Timer timer=new System.Windows.Forms.Timer { Interval=1000 };
        readonly EventWaitHandle wake;
        readonly NotifyIcon tray=new NotifyIcon();
        readonly ContextMenuStrip actions=new ContextMenuStrip();
        readonly ComboBox apps=new ComboBox();
        readonly TrackBar budget=new TrackBar();
        readonly NumericUpDown threshold=new NumericUpDown();
        readonly CheckBox alert=new CheckBox();
        readonly Label info, watts, reading, state, rate, status;
        readonly Button apply, release, refresh;
        readonly History cpu,ram,gpu;
        readonly ToolTip tips = new ToolTip();
        readonly ToolStripItem trayRelease;
        DesktopApp current;
        Process selected;
        long previousCpu, previousTick;
        bool above, closed;
        string remembered;
        readonly Panel canvas=new Panel();

        internal Dashboard(EventWaitHandle show)
        {
            wake=show;
            SuspendLayout();
            AutoScaleDimensions=new SizeF(96,96); AutoScaleMode=AutoScaleMode.Dpi;
            Text="PerfLimiter for Windows"; StartPosition=FormStartPosition.CenterScreen;
            BackColor=Color.FromArgb(17,20,25);ForeColor=Paper;
            FormBorderStyle=FormBorderStyle.FixedSingle; MaximizeBox=false;
            Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            AutoScroll=true; ClientSize=new Size(520,606);
            Font=new Font("Segoe UI",10f);
            Add(canvas,0,0,520,606,this);
            LabelAt("PerfLimiter",22,11,270,40,19,true,Paper);
            state=LabelAt("Monitoring",280,16,216,30,11,true,Aqua);
            state.TextAlign=ContentAlignment.MiddleRight;
            cpu=Graph("CPU",22,Amber);
            gpu=Graph("GPU engine",184,Color.FromArgb(160,178,255));
            ram=Graph("Memory",346,Aqua);
            tips.SetToolTip(gpu,"Busiest GPU engine. N/A means Windows did not report a reading.");
            info=LabelAt("Reading memory...",22,163,284,27,10,false,Muted);
            watts=LabelAt("",300,163,196,27,10,false,Muted); watts.TextAlign=ContentAlignment.MiddleRight;
            Rule(200);
            LabelAt("Desktop app",22,210,280,32,12,true,Paper);
            refresh=ActionButton("Refresh",390,210,108,33,false,delegate { Populate(); });
            apps.DropDownStyle=ComboBoxStyle.DropDownList; apps.FlatStyle=FlatStyle.Flat;
            apps.AccessibleName="Desktop app and process ID"; apps.BackColor=Sheet; apps.ForeColor=Paper;
            apps.Font=new Font("Segoe UI",11f);apps.IntegralHeight=true; apps.MaxDropDownItems=11;
            Add(apps,22,254,476,32,canvas);apps.SelectedIndexChanged+=delegate { Choose(); };
            reading=LabelAt("Choose a window to see its process.",22,289,476,25,10,false,Muted);
            LabelAt("CPU limit",22,323,250,29,12,true,Paper);
            rate=LabelAt("50%",300,321,196,32,14,true,Amber);rate.TextAlign=ContentAlignment.MiddleRight;
            budget.Minimum=5;budget.Maximum=95;budget.SmallChange=1;budget.LargeChange=5;
            budget.Value=50;budget.TickStyle=TickStyle.None;budget.AutoSize=false;
            budget.AccessibleName="Percentage of available CPU";budget.BackColor=BackColor;
            budget.ValueChanged+=delegate { rate.Text=budget.Value+"%"; Buttons(); };
            Add(budget,14,355,492,28,canvas);
            LabelAt("The cap covers the selected process and new children that join it.\nLower limits can slow work. Other existing processes stay unchanged.",22,384,476,47,9.6f,false,Muted);
            apply=ActionButton("Apply CPU limit",22,440,232,41,true,delegate { ApplyLimit(); });
            release=ActionButton("Release limit",266,440,232,41,false,delegate { Free(); });
            alert.AccessibleName="Memory alert";alert.AutoSize=false;alert.ForeColor=Paper;
            Add(alert,22,495,21,32,canvas);
            var alertName=LabelAt("Memory alert at",46,495,232,32,10,false,Muted);
            alertName.Click+=delegate { if(alert.Enabled) alert.Checked=!alert.Checked; };
            threshold.Minimum=64; threshold.Maximum=1048576; threshold.Increment=256; threshold.Value=4096;
            threshold.AccessibleName="Working set alert in megabytes"; threshold.BackColor=Sheet;threshold.ForeColor=Paper;
            threshold.BorderStyle=BorderStyle.FixedSingle;threshold.ThousandsSeparator=true;threshold.TextAlign=HorizontalAlignment.Right;
            Add(threshold,299,499,125,30,canvas);
            LabelAt("MB",436,495,62,32,10,false,Muted);
            alert.CheckedChanged+=delegate { above=false; };
            threshold.ValueChanged+=delegate { above=false; };
            Rule(540);
            status=LabelAt("Minimize to tray. Close to release and quit.",22,548,476,48,9.75f,false,Muted);
            actions.Items.Add("Open PerfLimiter",null,delegate { BringBack(); });
            trayRelease=actions.Items.Add("Release CPU limit",null,delegate { Free(); });
            actions.Items.Add("Release and quit",null,delegate { Close(); });
            tray.Icon=Icon;tray.Text="PerfLimiter";tray.ContextMenuStrip=actions;
            tray.MouseClick+=delegate(object sender,MouseEventArgs e){ if(e.Button==MouseButtons.Left) BringBack(); };
            tray.BalloonTipClicked+=delegate { BringBack(); };
            timer.Tick+=delegate { Sample(); };
            Resize+=delegate { if(WindowState==FormWindowState.Minimized) Hide(); };
            Shown+=delegate {
                Rectangle area=Screen.FromControl(this).WorkingArea;
                if (Height>area.Height-12 || Width>area.Width-12) {
                    Size=new Size(Math.Min(Width+SystemInformation.VerticalScrollBarWidth,area.Width-12),Math.Min(Height,area.Height-12));
                    Location=new Point(area.Left+(area.Width-Width)/2,area.Top+(area.Height-Height)/2);
                }
                tray.Visible=true; Populate(); Sample(); timer.Start();
            };
            FormClosing+=delegate(object sender,FormClosingEventArgs e){
                if (!Free() && e.CloseReason==CloseReason.UserClosing) { e.Cancel=true; BringBack(); }
            };
            ResumeLayout(true);
        }

        static void Add(Control c,int x,int y,int w,int h,Control parent)
        {
            c.SetBounds(x,y,w,h); parent.Controls.Add(c);
        }
        Label LabelAt(string title,int x,int y,int w,int h,float size,bool bold,Color color)
        {
            var label=new Label { Text=title,ForeColor=color,Font=new Font(bold ? "Segoe UI Semibold" : "Segoe UI",size),
                AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft,UseMnemonic=false };
            Add(label,x,y,w,h,canvas);return label;
        }
        History Graph(string name,int x,Color color)
        {
            var graph=new History(name,color); Add(graph,x,57,152,101,canvas);return graph;
        }
        void Rule(int y) { Add(new Panel {BackColor=Color.FromArgb(50,57,65)},22,y,476,1,canvas); }
        Button ActionButton(string name,int x,int y,int w,int h,bool bright,EventHandler handler)
        {
            var b=new ActionControl {Text=name,FlatStyle=FlatStyle.Flat,Cursor=Cursors.Hand,BackColor=bright ? Amber : Sheet,
                ForeColor=bright ? BackColor : Paper,Font=new Font("Segoe UI Semibold",10f)};
            b.FlatAppearance.BorderSize=0;
            Add(b,x,y,w,h,canvas); b.Click+=handler;return b;
        }
        void BringBack() { Show(); WindowState=FormWindowState.Normal; Activate(); }
        void Note(string message,bool warn)
        {
            status.Text=message;status.ForeColor=warn ? Amber : Muted;
            tips.SetToolTip(status,message);
            if (warn && !Visible && remembered!=message) tray.ShowBalloonTip(4500,"PerfLimiter",message,ToolTipIcon.Warning);
            remembered=message;
        }
        void Buttons()
        {
            bool active=limit.Percent!=0;
            release.Enabled=trayRelease.Enabled=active;
            apps.Enabled=refresh.Enabled=!active;
            budget.Enabled=alert.Enabled=current!=null;
            threshold.Enabled=true;
            apply.Enabled=current!=null && budget.Value!=limit.Percent;
            apply.Text=active ? "Update CPU limit" : "Apply CPU limit";
            apply.BackColor=Amber;
            state.Text=active ? "CPU capped at "+limit.Percent+"%" : "Monitoring";
            state.ForeColor=active ? Amber : Aqua;
        }
        void Populate()
        {
            if(limit.Percent!=0) return;
            var list=new List<DesktopApp>();
            foreach (Process p in Process.GetProcesses()) using(p) {
                try {
                    if (p.MainWindowHandle!=IntPtr.Zero) list.Add(new DesktopApp(p));
                } catch (Exception) { /* The process may have exited or be protected. */ }
            }
            list.Sort((a,b)=>String.Compare(a.ToString(),b.ToString(),StringComparison.OrdinalIgnoreCase));
            apps.BeginUpdate();
            try {
                apps.Items.Clear(); apps.Items.Add(list.Count==0 ? "Open an app, then press Refresh" : "Select a running app");
                foreach(var a in list) apps.Items.Add(a);
                apps.SelectedIndex=0;
            } finally { apps.EndUpdate(); }
            Buttons();
        }
        void Choose()
        {
            if (limit.Percent!=0) return;
            limit.Dispose();
            if (selected!=null) selected.Dispose();
            selected=null; current=null; previousTick=0;alert.Checked=false;above=false;
            reading.Text="Choose a window to see its process.";
            var next=apps.SelectedItem as DesktopApp;
            if (next!=null) {
                try {
                    selected=Process.GetProcessById(next.Id);
                    if (!next.Matches(selected)) throw new InvalidOperationException();
                    current=next;
                    Note("Only this process is monitored. Apply a limit to change its CPU budget.",false);
                    UpdateProcess();
                } catch { Note("This process is unavailable. Refresh the list.",true); current=null; }
            }
            Buttons();
        }
        void ApplyLimit()
        {
            if (current==null) return;
            if (limit.Percent==0 && MessageBox.Show(this,"Apply a "+budget.Value+"% CPU cap to "+current+"?\n\nNew child processes may share this limit. Windows keeps the job association until the app exits, even after you release its CPU cap. Some apps, including games, may reject job membership.",
                "Confirm CPU limit",MessageBoxButtons.OKCancel,MessageBoxIcon.Information,MessageBoxDefaultButton.Button2)!=DialogResult.OK) return;
            if(current==null) return;
            try {
                limit.Apply(current,budget.Value);
                Note("Minimize to keep the cap active. Release the limit before choosing another app.",false);
            } catch(Exception ex) { Note("Could not apply the limit. "+ex.Message,true); }
            Buttons();
        }
        bool Free()
        {
            try {
                limit.Release();
                Note("CPU limit off. Minimize to tray or close to quit.",false);
                Buttons();return true;
            } catch (Exception ex) {
                Note("Release failed. Retry or restart the target app. "+ex.Message,true);
                Buttons();return false;
            }
        }
        void UpdateProcess()
        {
            if(current==null) return;
            try {
                selected.Refresh();
                if(!current.Matches(selected)) throw new InvalidOperationException();
                long tick=Stopwatch.GetTimestamp(), total=selected.TotalProcessorTime.Ticks;
                long mb=selected.WorkingSet64/(1024*1024);
                string pct=previousTick==0 || tick<=previousTick ? "..." :
                    Math.Max(0,Math.Min(100,100.0*(total-previousCpu)/TimeSpan.TicksPerSecond*Stopwatch.Frequency/(tick-previousTick)/Environment.ProcessorCount)).ToString("0.0")+"%";
                previousCpu=total;previousTick=tick;
                reading.Text="CPU  "+pct+"      /      Working set  "+mb.ToString("N0")+" MB";
                bool crossed=alert.Checked && mb>=threshold.Value;
                if (crossed && !above) {
                    string message=current.Name+" is using "+mb.ToString("N0")+" MB of RAM.";
                    tray.ShowBalloonTip(5000,"Memory alert",message,ToolTipIcon.Info);
                    Note(message,false);
                }
                above=crossed;
            } catch {
                if (Free()) { apps.SelectedIndex=0; Note("App closed or unavailable. CPU limit released. Refresh to find another app.",false); }
            }
        }
        internal void Sample()
        {
            if(wake.WaitOne(0)) BringBack();
            if (!limit.Healthy && Free()) Note("Recovery process stopped. CPU limit released.",true);
            UpdateProcess();
            monitor.Tick();
            cpu.Add(monitor.Cpu);gpu.Add(monitor.GpuLoad);ram.Add(monitor.Ram);
            info.Text=monitor.MemoryText;watts.Text=monitor.Power;
            tray.Text="PerfLimiter  |  CPU "+(monitor.Cpu<0 ? "..." : Math.Round(monitor.Cpu)+"%")+"  |  "+state.Text;
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg==0x218 && (m.WParam.ToInt32()==4 || m.WParam.ToInt32()==18) && limit!=null && limit.Percent!=0)
                Free();
            base.WndProc(ref m);
        }
        internal void Cleanup()
        {
            if (closed) return;
            closed=true;
            timer.Stop();timer.Dispose();tray.Visible=false;tray.Dispose();actions.Dispose();tips.Dispose();
            monitor.Dispose();if(selected!=null) selected.Dispose();
            limit.Dispose();
        }
    }
}
