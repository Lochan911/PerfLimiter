using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows.Forms;
using System.Threading;

namespace PerfLimiter
{
    internal static class UserInterface
    {
        internal static void Run()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using(var signal = new EventWaitHandle(false,EventResetMode.AutoReset))
            using(var form = new Dashboard(signal))
            try {
                form.Show();
                for(int i=0;i<60;i++) { Application.DoEvents();Thread.Sleep(130);form.Sample(); }
                if (!form.Visible || form.Text!="PerfLimiter for Windows") throw new Exception("Dashboard did not open.");
                Control panel=form.Controls[0];
                using(var shot=new Bitmap(panel.Width,panel.Height)) {
                    panel.DrawToBitmap(shot,new Rectangle(Point.Empty,panel.Size));
                    shot.Save("out/dashboard.png",ImageFormat.Png);
                }
                Console.WriteLine("PASS dashboard render "+panel.Width+" x "+panel.Height);
                int graphs=0;
                foreach(Control c in panel.Controls) {
                    if (c is History) graphs++;
                    if (c.Text=="Apply CPU limit" && c.Enabled) throw new Exception("Limit available without a selected process.");
                    if (c.Text=="Release limit" && c.Enabled) throw new Exception("Release enabled when idle.");
                    if (c.Text=="Refresh") ((Button)c).PerformClick();
                    if (c.Left<0 || c.Right>panel.Width || c.Bottom>panel.Height) throw new Exception("Off-panel control "+c.Text);
                }
                if (graphs!=3) throw new Exception("Incomplete monitor.");
                Console.WriteLine("PASS monitor layout, refresh and default controls");
                form.WindowState=FormWindowState.Minimized; Application.DoEvents();
                if(form.Visible) throw new Exception("Minimize did not hide dashboard.");
                signal.Set(); form.Sample(); Application.DoEvents();
                if(!form.Visible || form.WindowState!=FormWindowState.Normal) throw new Exception("Tray restore failed.");
                Console.WriteLine("PASS minimize and reopen");
                form.Close(); Application.DoEvents();
            } finally { form.Cleanup(); }
        }
    }
}
