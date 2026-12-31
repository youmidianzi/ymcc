// Read only Windows RAPL package energy. Do not add PP0/PP1 to the package.
// Sampling and counter initialization must never block the control heartbeat.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Diagnostics;
using System.Threading;
using System.Windows.Forms;
using System.Collections.Generic;

namespace Ymcc.Cooling {
    public sealed class PackageMeter : IDisposable {
        PerformanceCounter counter;
        CounterSample previous;
        bool primed;
        volatile bool closed;
        int busy;
        long stamp, retry;
        double watts=Double.NaN;
        public static double FromEnergy(long deltaPwh,double seconds) {
            if(seconds<.45 || seconds>6 || deltaPwh<=0)return Double.NaN;
            double w=deltaPwh*3.6e-9/seconds;
            return w>0 && w<=500?w:Double.NaN;
        }
        public double Watts {
            get{
                long age=DateTime.UtcNow.Ticks-Interlocked.Read(ref stamp);
                return !closed && age>=0 && age<6*TimeSpan.TicksPerSecond?Interlocked.CompareExchange(ref watts,0,0):Double.NaN;
            }
        }
        public void Sample(){
            if(closed || DateTime.UtcNow.Ticks<Interlocked.Read(ref retry) ||
               Interlocked.CompareExchange(ref busy,1,0)!=0)return;
            ThreadPool.QueueUserWorkItem(delegate {
                double value=Double.NaN;
                try{
                    if(closed)return;
                    if(counter==null)counter=new PerformanceCounter("Energy Meter","Power","RAPL_Package0_PKG",true);
                    var now=counter.NextSample();
                    if(now.CounterType!=PerformanceCounterType.AverageCount64)throw new InvalidOperationException();
                    if(primed){
                        double dt=(now.TimeStamp100nSec-previous.TimeStamp100nSec)/1e7;
                        double raw=FromEnergy(now.RawValue-previous.RawValue,dt);
                        // On this machine the average counter reports milliwatts.
                        // Reject discontinuities and changes in counter scale.
                        if(now.BaseValue>previous.BaseValue && !Double.IsNaN(raw)){
                            double native=CounterSample.Calculate(previous,now)/1000.0;
                            if(Math.Abs(raw-native)<Math.Max(.3,raw*.08))value=raw;
                        }
                    }
                    previous=now;primed=true;
                }catch{
                    primed=false;CloseCounter();
                    Interlocked.Exchange(ref retry,DateTime.UtcNow.AddSeconds(45).Ticks);
                }finally{
                    Interlocked.Exchange(ref watts,value);
                    Interlocked.Exchange(ref stamp,DateTime.UtcNow.Ticks);
                    Interlocked.Exchange(ref busy,0);
                    if(closed)CloseCounter();
                }
            });
        }
        void CloseCounter(){var c=Interlocked.Exchange(ref counter,null);if(c!=null)c.Dispose();}
        public void Dispose(){closed=true;if(Interlocked.CompareExchange(ref busy,1,0)==0)CloseCounter();}
    }

    public sealed class CurveDesk : Panel {
        readonly Color dim=Color.FromArgb(161,180,203),mint=Color.FromArgb(110,239,211);
        readonly int[][] axis={new int[]{50,62,72,82,92},new int[]{38,48,58,68,78}};
        readonly int[] choice={0,2};
        readonly int[] temperature={-1,-1};
        int[] values=new int[20], targets=new int[0], rpm=new int[0];
        int selected=-1,drag=-1,layer;
        bool locked;
        public bool Together=true;
        public bool RpmMapped {get;set;}
        public bool Live {get;private set;}
        public string Draft {get;private set;}
        public event EventHandler Edited;
        struct PointW {public long tick;public double cpu,gpu;}
        readonly List<PointW> history=new List<PointW>();
        public CurveDesk(){
            SetStyle(ControlStyles.Selectable|ControlStyles.OptimizedDoubleBuffer|ControlStyles.AllPaintingInWmPaint|ControlStyles.UserPaint,true);
            TabStop=true;DoubleBuffered=true;BackColor=Ink.Base;
            AccessibleName="风扇曲线。点击通道后选择锚点，方向键调整";
            Size=new Size(1096,674);
            LoadPoints(new int[]{35,40,50,67,86,35,40,50,67,86,35,40,50,67,86,35,40,50,67,86},"均衡");
        }
        public int[] Points {get{return (int[])values.Clone();}}
        public void LoadPoints(int[] pts,string name){
            if(locked || pts.Length!=20)return;
            for(int k=0;k<20;k++)if(pts[k]<35||pts[k]>100||k%5!=0&&pts[k]<pts[k-1])throw new ArgumentException("points");
            values=(int[])pts.Clone();Draft=name;selected=drag=-1;Invalidate();
        }
        public void Observe(int cpu,int gpu,int[] speeds,int[] requests,bool live,bool busy){
            temperature[0]=cpu;temperature[1]=gpu;rpm=speeds;targets=requests;
            Live=live;locked=live||busy;
            if(locked){drag=-1;Capture=false;}
            Invalidate();
        }
        public void Energy(long now,double cpu,double gpu){
            if(history.Count>0 && now<=history[history.Count-1].tick)return;
            history.Add(new PointW{tick=now,cpu=cpu,gpu=gpu});
            while(history.Count>0 && (now-history[0].tick>60000||history.Count>90))history.RemoveAt(0);
            Invalidate(new Rectangle(703,92,368,225));
        }
        public void ResetHistory(){history.Clear();Invalidate();}
        static void Write(Graphics g,string s,int x,int y,int w,int h,int px,Color c,bool bold=false,bool center=false){
            using(var f=new Font("Microsoft YaHei UI",px,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
                TextRenderer.DrawText(g,s,f,new Rectangle(x,y,w,h),c,TextFormatFlags.VerticalCenter|TextFormatFlags.SingleLine|
                    TextFormatFlags.NoPrefix|TextFormatFlags.NoPadding|(center?TextFormatFlags.HorizontalCenter:TextFormatFlags.Left));
        }
        int X(int i,int k){return 94+(axis[i][k]-axis[i][0])*535/(axis[i][4]-axis[i][0]);}
        int Y(int i,int v){return 301+i*260-(v-35)*2;}
        void Alter(int index,int v){
            if(locked||index<0||index>=20)return;
            int k=index%5, row=index/5;
            for(int j=0;j<4;j++){
                if(j!=row && (!Together||row/2!=j/2))continue;
                int n=j*5+k;
                int lo=k==0?35:values[n-1],hi=k==4?100:values[n+1];
                values[n]=Math.Max(lo,Math.Min(hi,v));
            }
            Draft="自定义"; Invalidate();
            if(Edited!=null)Edited(this,EventArgs.Empty);
        }
        protected override void OnMouseDown(MouseEventArgs e){
            base.OnMouseDown(e);if(e.Button!=MouseButtons.Left)return;
            Focus();
            int i=e.Y<348?0:1, y=e.Y-i*260;
            if(y>=108 && y<=149 && e.X>=394 && e.X<654){
                choice[i]=i*2+(e.X>=524?1:0);layer=i;selected=choice[i]*5+2;Invalidate();return;
            }
            if(locked||y<148||y>316)return;
            for(int k=0;k<5;k++){
                int index=choice[i]*5+k;
                if(Math.Abs(e.X-X(i,k))<=22 && Math.Abs(e.Y-Y(i,values[index]))<=25){
                    layer=i;selected=drag=index;Capture=true;Invalidate();return;
                }
            }
        }
        protected override void OnMouseMove(MouseEventArgs e){
            base.OnMouseMove(e);
            if(drag>=0 && Capture && !locked)Alter(drag,35+(301+layer*260-e.Y)/2);
        }
        protected override void OnMouseUp(MouseEventArgs e){base.OnMouseUp(e);drag=-1;Capture=false;}
        protected override void OnMouseCaptureChanged(EventArgs e){base.OnMouseCaptureChanged(e);if(!Capture)drag=-1;}
        protected override bool IsInputKey(Keys k){return k==Keys.Left||k==Keys.Right||k==Keys.Up||k==Keys.Down||base.IsInputKey(k);}
        protected override void OnKeyDown(KeyEventArgs e){
            base.OnKeyDown(e);if(locked)return;
            if(selected<0)selected=0;
            if(e.KeyCode==Keys.Left||e.KeyCode==Keys.Right){
                selected=Math.Max(0,Math.Min(19,selected+(e.KeyCode==Keys.Left?-1:1)));
                layer=selected/10;choice[layer]=selected/5;Invalidate();
            }else if(e.KeyCode==Keys.Up||e.KeyCode==Keys.Down)Alter(selected,values[selected]+(e.KeyCode==Keys.Up?1:-1));
        }
        void DrawCurve(Graphics g,int i){
            int y=96+i*260, ch=choice[i];
            Color color=i==0?Ink.Blue:Ink.Violet;
            Ink.Box(g,new Rectangle(24,y,659,248),Ink.Panel,Ink.Edge,18);
            Write(g,(i==0?"CPU":"GPU")+"   "+(temperature[i]>0?temperature[i]+"°C":"—"),46,y+11,146,38,21,color,true);
            Write(g,"风扇增强量  /  %",208,y+15,169,30,13,dim);
            for(int j=0;j<2;j++){
                int id=i*2+j,x=395+j*130;
                bool on=ch==id;
                Ink.Box(g,new Rectangle(x,y+13,124,34),on?Color.FromArgb(31,48,67):Ink.Panel,on?color:Ink.Edge,10);
                string tab=RpmMapped?"0"+(id+1)+"  ·  "+(rpm.Length>id&&rpm[id]>0?rpm[id].ToString():"—")+" 转":"曲线 0"+(id+1);
                Write(g,tab,x,y+13,124,34,13,on?color:dim,on,true);
            }
            using(var grid=new Pen(Ink.Edge)){
                grid.DashStyle=DashStyle.Dash;
                foreach(int v in new int[]{35,50,75,100}){
                    int ty=Y(i,v);
                    g.DrawLine(grid,94,ty,629,ty);
                    Write(g,v.ToString(),42,ty-10,38,20,12,dim,false,true);
                }
            }
            if(temperature[i]>0){
                int t=Math.Max(axis[i][0],Math.Min(axis[i][4],temperature[i]));
                int x=94+(t-axis[i][0])*535/(axis[i][4]-axis[i][0]);
                using(var p=new Pen(Color.FromArgb(155,mint),1.4f)){p.DashStyle=DashStyle.Dot;g.DrawLine(p,x,y+64,x,y+207);}
                using(var b=new SolidBrush(mint))g.FillEllipse(b,x-3,y+202,6,6);
            }
            var line=new PointF[5];
            for(int pass=0;pass<2;pass++){
                int a=(pass==1?ch:(ch^1))*5;
                for(int k=0;k<5;k++)line[k]=new PointF(X(i,k),Y(i,values[a+k]));
                if(pass==1)using(var path=new GraphicsPath()){
                    path.AddLines(line);path.AddLine(629,y+206,94,y+206);path.CloseFigure();
                    using(var brush=new LinearGradientBrush(new Point(0,y+64),new Point(0,y+210),Color.FromArgb(64,color),Color.FromArgb(3,color)))g.FillPath(brush,path);
                }
                using(var pen=new Pen(pass==1?color:Color.FromArgb(130,color),pass==1?2.8f:1.4f)){
                    if(pass==0)pen.DashStyle=DashStyle.Dash;
                    g.DrawLines(pen,line);
                }
            }
            using(var dot=new SolidBrush(color))
            using(var edge=new Pen(color,1.5f))
            using(var fill=new SolidBrush(Ink.Panel)){
                for(int k=0;k<5;k++){
                    int idx=ch*5+k,x=X(i,k),yy=Y(i,values[idx]);
                    g.FillEllipse(fill,x-7,yy-7,14,14);g.DrawEllipse(edge,x-7,yy-7,14,14);
                    g.FillEllipse(dot,x-3,yy-3,6,6);
                    if(selected==idx)g.DrawEllipse(edge,x-11,yy-11,22,22);
                    Write(g,values[idx]+"%",x-31,yy-28,62,20,13,Ink.Light,true,true);
                    Write(g,axis[i][k]+"°",x-25,y+212,50,25,13,dim,false,true);
                }
            }
        }
        void DrawPower(Graphics g){
            Ink.Box(g,new Rectangle(701,96,370,248),Ink.Panel,Ink.Edge,18);
            Write(g,"实测功耗",722,108,162,32,17,Ink.Light,true);
            Write(g,"近 60 秒",978,111,85,27,13,dim);
            double scale=50;
            foreach(var v in history){
                if(v.cpu>scale)scale=v.cpu;
                if(v.gpu>scale)scale=v.gpu;
            }
            scale=Math.Ceiling(scale/25)*25;
            using(var p=new Pen(Ink.Edge)){
                for(int q=0;q<=2;q++)g.DrawLine(p,724,215+44*q,1048,215+44*q);
            }
            Write(g,scale+" W",725,192,78,20,11,dim);
            Write(g,"封装和显卡读数不含其他部件",723,310,332,23,12,dim);
            for(int j=0;j<2;j++){
                var ink=j==0?Ink.Blue:Ink.Violet;
                int x=722+166*j;
                double val=Double.NaN;
                if(history.Count>0){
                    long end=history[history.Count-1].tick,prev=-1;
                    PointF last=new PointF();
                    using(var pen=new Pen(ink,2.1f))
                    using(var b=new SolidBrush(ink)){
                        foreach(var s in history){
                            val=j==0?s.cpu:s.gpu;
                            if(Double.IsNaN(val)){prev=-1;continue;}
                            var pt=new PointF(1047-(end-s.tick)*322/60000f,303-(float)(val*88/scale));
                            if(prev>=0 && s.tick-prev<5500)g.DrawLine(pen,last,pt);
                            prev=s.tick;last=pt;
                        }
                        if(prev>=0)g.FillEllipse(b,last.X-3,last.Y-3,6,6);
                    }
                }
                Write(g,j==0?"CPU 封装":"GPU",x,142,157,21,13,ink,true);
                Write(g,Double.IsNaN(val)?"— W":val.ToString("0.0")+" W",x,160,163,34,22,Ink.Light,true);
            }
        }
        protected override void OnPaint(PaintEventArgs e){
            var g=e.Graphics;g.Clear(Ink.Base);g.SmoothingMode=SmoothingMode.AntiAlias;
            Write(g,"智能风扇曲线",165,15,241,36,23,Ink.Light,true);
            Write(g,"youmidianzi.com    /    "+(Live?"正在调节":"预览")+"    ·    "+Draft,166,50,330,24,13,Live?mint:dim);
            DrawCurve(g,0);DrawCurve(g,1);DrawPower(g);
            Ink.Box(g,new Rectangle(701,356,370,248),Ink.Panel,Ink.Edge,18);
            Write(g,Live?"增强请求":"曲线预览",723,368,192,32,17,Ink.Light,true);
            string speeds="温度决定增强量，实际转速见左侧";
            if(!RpmMapped){
                speeds="转速待确认";
                if(rpm.Length==4)speeds="按通道  "+String.Join(" / ",Array.ConvertAll(rpm,n=>n>0?n.ToString():"—"))+" RPM";
            }
            Write(g,speeds,723,400,332,24,13,dim);
            for(int j=0;j<4;j++){
                int x=723+j*83;
                Write(g,(j<2?"CPU":"GPU")+" 0"+(j+1),x,439,82,26,13,j<2?Ink.Blue:Ink.Violet,true);
                Write(g,targets.Length==4?targets[j]+"%":"—",x,467,84,39,23,Ink.Light,true);
            }
            Write(g,"拖动圆点调节  ·  竖线标记当前温度",25,618,409,28,13,dim);
            Write(g,"仅增强散热    /    升温快调，稳定降温后渐缓",25,645,454,24,12,dim);
        }
    }
}
