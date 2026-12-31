// Presentation only. Native Windows controls, no WebView, timer or background thread.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Windows.Forms;

namespace Ymcc.Cooling {
    internal static class Ink {
        internal static Color Base=Color.FromArgb(11,15,23), Panel=Color.FromArgb(22,30,43),
            Edge=Color.FromArgb(53,67,85), Light=Color.FromArgb(238,245,253),
            Blue=Color.FromArgb(104,220,255), Violet=Color.FromArgb(188,161,255);
        internal static GraphicsPath Shape(Rectangle r,int radius){
            var p=new GraphicsPath();
            int d=radius*2;
            p.AddArc(r.X,r.Y,d,d,180,90);
            p.AddArc(r.Right-d,r.Y,d,d,270,90);
            p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);
            p.AddArc(r.X,r.Bottom-d,d,d,90,90);
            p.CloseFigure();
            return p;
        }
        internal static void Box(Graphics g,Rectangle bounds,Color fill,Color edge,int radius){
            using(var path=Shape(bounds,radius))
            using(var b=new SolidBrush(fill))
            using(var p=new Pen(edge)){
                g.FillPath(b,path);g.DrawPath(p,path);
            }
        }
        internal static readonly Color Card=Color.FromArgb(17,26,41), Muted=Color.FromArgb(153,176,204), Mint=Color.FromArgb(111,243,211);
        internal static void Glow(Graphics g,float x,float y,float radius,Color color,int alpha){
            using(var path=new GraphicsPath()){
                path.AddEllipse(x-radius,y-radius,2*radius,2*radius);
                using(var gradient=new PathGradientBrush(path)){
                    gradient.CenterColor=Color.FromArgb(alpha,color);
                    gradient.SurroundColors=new[]{Color.FromArgb(0,color)};
                    g.FillPath(gradient,path);
                }
            }
        }
        internal static void Type(Graphics g,string label,float x,float y,int px,Color color,bool strong=false,bool number=false){
            g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
            using(var f=new Font(number?"Bahnschrift":"Microsoft YaHei UI",px,strong?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
            using(var b=new SolidBrush(color))
            using(var fmt=new StringFormat{Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center,FormatFlags=StringFormatFlags.NoWrap}){
                g.DrawString(label,f,b,new PointF(x,y),fmt);
            }
        }
        internal static void Plot(Graphics g,System.Collections.Generic.List<PointF> segment,Color c,bool live,int bottom){
            if(segment.Count==0)return;
            PointF last=segment[segment.Count-1];
            if(segment.Count>1){
                var points=segment.ToArray();
                using(var area=new GraphicsPath())
                using(var wash=new LinearGradientBrush(new Rectangle(0,bottom-96,1,96),Color.FromArgb(101,c),Color.FromArgb(0,c),90f))
                using(var thin=new Pen(c,2f))
                using(var bloom=new Pen(Color.FromArgb(24,c),6)){
                    area.AddLines(points);area.AddLine(last.X,bottom,points[0].X,bottom);area.CloseFigure();
                    g.FillPath(wash,area);thin.LineJoin=bloom.LineJoin=LineJoin.Round;
                    g.DrawLines(bloom,points);g.DrawLines(thin,points);
                }
            }
            if(live)Ink.Glow(g,last.X,last.Y,14,c,190);
            float r=live?3.7f:2;
            using(var dot=new SolidBrush(c))g.FillEllipse(dot,last.X-r,last.Y-r,2*r,2*r);
            segment.Clear();
        }
        internal static void Center(Graphics g, Control c, Color ink, string caption){
            using(var fmt=new StringFormat{Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center,FormatFlags=StringFormatFlags.NoWrap})
            using(var b=new SolidBrush(ink)){
                g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
                g.DrawString(caption,c.Font,b,c.ClientRectangle,fmt);
            }
        }
    }

    public sealed class DisplayLabel : Label {
        protected override void OnPaint(PaintEventArgs e){
            using(var fmt=new StringFormat{Alignment=TextAlign==ContentAlignment.MiddleRight?StringAlignment.Far:StringAlignment.Near,
                LineAlignment=StringAlignment.Center,Trimming=StringTrimming.EllipsisCharacter})
            using(var b=new SolidBrush(ForeColor)){
                var rect=new Rectangle(Padding.Left,Padding.Top,Width-Padding.Horizontal,Height-Padding.Vertical);
                e.Graphics.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
                e.Graphics.DrawString(Text,Font,b,rect,fmt);
            }
        }
    }

    public sealed class ActionButton : Button {
        public bool Primary { get; set; }
        public Color Surround=Ink.Base;
        bool over;
        public ActionButton(){FlatStyle=FlatStyle.Flat;FlatAppearance.BorderSize=0;DoubleBuffered=true;}
        protected override void OnMouseEnter(EventArgs e){base.OnMouseEnter(e);over=true;Invalidate();}
        protected override void OnMouseLeave(EventArgs e){base.OnMouseLeave(e);over=false;Invalidate();}
        protected override void OnPaint(PaintEventArgs e){
            Graphics g=e.Graphics;
            g.SmoothingMode=SmoothingMode.AntiAlias;
            g.Clear(Surround);
            Color edge=Focused||over&&Enabled?Ink.Blue:Ink.Edge;
            Color text=Enabled?ForeColor:Color.FromArgb(128,144,163);
            var rect=new Rectangle(1,1,Width-3,Height-3);
            if(Primary && Enabled){
                using(var path=Ink.Shape(rect,11))
                using(var b=new LinearGradientBrush(rect,Color.FromArgb(128,244,213),Color.FromArgb(109,217,248),10f)){
                    g.FillPath(b,path);
                    if(over||Focused)g.DrawPath(Pens.White,path);
                }
                text=Ink.Base;
            }else{
                Ink.Box(g,rect,Enabled?(over?Color.FromArgb(37,54,72):Ink.Panel):Color.FromArgb(18,24,35),edge,10);
            }
            Ink.Center(g,this,text,Text);
        }
    }

    public sealed class Picker : ComboBox {
        public Color Surround=Ink.Base;
        public Picker(){
            DropDownStyle=ComboBoxStyle.DropDownList;
            DrawMode=DrawMode.OwnerDrawFixed;
            SetStyle(ControlStyles.UserPaint|ControlStyles.OptimizedDoubleBuffer,true);
        }
        protected override void OnSelectedIndexChanged(EventArgs e){base.OnSelectedIndexChanged(e);Invalidate();}
        protected override void OnPaint(PaintEventArgs e){
            var g=e.Graphics;g.Clear(Surround);g.SmoothingMode=SmoothingMode.AntiAlias;
            Ink.Box(g,new Rectangle(1,1,Width-3,Height-3),Ink.Panel,Focused?Ink.Blue:Ink.Edge,9);
            var ink=Enabled?ForeColor:Color.FromArgb(127,144,163);
            TextRenderer.DrawText(g,Text,Font,new Rectangle(10,0,Width-40,Height),ink,
                TextFormatFlags.VerticalCenter|TextFormatFlags.SingleLine|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix);
            using(var p=new Pen(ink,1.6f)){
                int x=Width-19,y=Height/2;
                g.DrawLines(p,new Point[]{new Point(x-4,y-2),new Point(x,y+2),new Point(x+4,y-2)});
            }
        }
    }

    // Keep keyboard adjustment and pointer capture. A change updates the draft only.
    public sealed class Fader : Control {
        public event EventHandler Scroll;
        int level;
        public int Value {
            get{return level;}
            set{
                int n=Math.Max(0,Math.Min(100,value));
                if(n==level)return;
                level=n;Invalidate();
            }
        }
        public Fader(){
            DoubleBuffered=true;TabStop=true;AccessibleRole=AccessibleRole.Slider;
            Cursor=Cursors.Hand;BackColor=Ink.Base;
        }
        void Drag(int next){
            if(!Enabled)return;
            int before=Value;
            Value=next;
            if(before!=Value && Scroll!=null)Scroll(this,EventArgs.Empty);
        }
        public bool Vertical;
        bool missing;
        int previous=-1;
        public bool Missing {get{return missing;}set{if(value!=missing){missing=value;Invalidate();}}}
        public int Previous {get{return previous;}set{if(value!=previous){previous=value;Invalidate();}}}
        public float Zoom=1;
        public int LevelAt(int x,int y){
            double v=Vertical?(Height-12*Zoom-y)/Math.Max(1,Height-24*Zoom):(x-12)*1.0/Math.Max(1,Width-24);
            return Math.Max(0,Math.Min(100,(int)Math.Round(v*100)));
        }
        void Liquid(Graphics g){
            g.ScaleTransform(Zoom,Zoom);
            int width=(int)Math.Round(Width/Zoom),height=(int)Math.Round(Height/Zoom);
            int mid=width/2, mark=height-12-(height-24)*Value/100;
            Color accent=Missing?Ink.Muted:ForeColor;
            var slot=new Rectangle(2,2,width-5,height-5);
            using(var path=Ink.Shape(slot,16)){
                var state=g.Save();g.SetClip(path,CombineMode.Intersect);
                using(var dark=new LinearGradientBrush(slot,Color.FromArgb(7,15,29),Color.FromArgb(22,35,56),90f))g.FillPath(dark,path);
                if(!Missing){
                    int y=mark-8;
                    using(var top=Ink.Shape(new Rectangle(2,y,width-5,height+20),13))
                    using(var grad=new LinearGradientBrush(new Rectangle(0,y,1,height-y+1),accent,Ink.Card,90f)){
                        grad.InterpolationColors=new ColorBlend{Positions=new[]{0f,.043f,.28f,1f},
                            Colors=new[]{Color.FromArgb(234,252,255),accent,Color.FromArgb(165,accent),Color.FromArgb(31,accent)}};
                        g.FillPath(grad,top);
                    }
                    Ink.Glow(g,mid,y,mid+12,accent,88);
                    if(Previous>=0&&Previous<=100&&Previous!=Value){
                        int before=height-12-(height-24)*Previous/100;
                        using(var marker=new Pen(Color.White,2))g.DrawLine(marker,width-16,before,width-7,before);
                    }
                    using(var grip=new Pen(Color.White,3.5f)){
                        grip.StartCap=grip.EndCap=LineCap.Round;
                        g.DrawLine(grip,mid-21,mark,mid+21,mark);
                    }
                }
                using(var p=new Pen(Color.FromArgb(70,Ink.Light))){
                    for(int i=1;i<10;i++){
                        float tick=12+(height-24)*i/10f;int len=i==5?15:10;
                        g.DrawLine(p,6,tick,len,tick);g.DrawLine(p,width-len,tick,width-6,tick);
                    }
                }
                g.Restore(state);
                using(var p=new Pen(Focused?Color.White:Color.FromArgb(Missing?56:143,accent),Focused?2:1.2f))g.DrawPath(p,path);
            }
            int ty=Missing?height/2:(mark<height-43?height-25:height-65);
            Ink.Type(g,Missing?"—":Value+"%",mid,ty,25,Ink.Light,false,true);
        }
        protected override void OnMouseDown(MouseEventArgs e){
            base.OnMouseDown(e);
            if(e.Button==MouseButtons.Left){Focus();Capture=true;Drag(LevelAt(e.X,e.Y));}
        }
        protected override void OnMouseMove(MouseEventArgs e){
            base.OnMouseMove(e);
            if(Capture && e.Button==MouseButtons.Left)Drag(LevelAt(e.X,e.Y));
        }
        protected override void OnMouseUp(MouseEventArgs e){base.OnMouseUp(e);Capture=false;}
        protected override bool IsInputKey(Keys k){
            return k==Keys.Left||k==Keys.Right||k==Keys.Up||k==Keys.Down||base.IsInputKey(k);
        }
        protected override void OnKeyDown(KeyEventArgs e){
            base.OnKeyDown(e);
            switch(e.KeyCode){
                case Keys.Left:case Keys.Down: Drag(Value-1);break;
                case Keys.Right:case Keys.Up: Drag(Value+1);break;
                case Keys.Home: Drag(0);break;
                case Keys.End: Drag(100);break;
                case Keys.PageUp: Drag(Value+5);break;
                case Keys.PageDown: Drag(Value-5);break;
                default:return;
            }
            e.Handled=true;
        }
        protected override void OnGotFocus(EventArgs e){base.OnGotFocus(e);Invalidate();}
        protected override void OnLostFocus(EventArgs e){base.OnLostFocus(e);Invalidate();}
        protected override void OnPaint(PaintEventArgs e){
            var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
            if(Vertical){Liquid(g);return;}
            int y=Height/2,x=12+(Width-24)*Value/100;
            Color c=Enabled?ForeColor:Ink.Edge;
            using(var p=new Pen(Color.FromArgb(41,53,72),6)){
                p.StartCap=p.EndCap=LineCap.Round;
                g.DrawLine(p,12,y,Width-12,y);
                p.Color=c;
                if(Value>0)g.DrawLine(p,12,y,x,y);
            }
            using(var b=new SolidBrush(Color.FromArgb(Focused?85:38,c))){
                g.FillEllipse(b,x-11,y-11,22,22);b.Color=c;
                g.FillEllipse(b,x-8,y-8,16,16);
                if(Enabled)g.FillEllipse(Brushes.White,x-4,y-4,8,8);
            }
        }
    }


    // Read-only RPM history. A line is a trace of observed RPM, never a target or duty cycle.
    public sealed class ChannelGrid : Control {
        struct Reading { public long stamp; public int[] rpm; }
        readonly System.Collections.Generic.List<Reading> points=new System.Collections.Generic.List<Reading>();
        readonly Color[] accents={Ink.Blue,Ink.Violet,Color.FromArgb(93,237,203),Color.FromArgb(161,192,252)};
        readonly Color low=Color.FromArgb(151,174,196);
        public ChannelGrid(){DoubleBuffered=true;BackColor=Ink.Base;TabStop=false;AccessibleName="四路风扇实测转速";}
        public void ClearHistory(){points.Clear();Invalidate();}
        public void Observe(long stamp,int[] rpm){
            if(rpm==null||rpm.Length!=4||stamp<=0)return;
            if(points.Count>0&&stamp<=points[points.Count-1].stamp)return;
            while(points.Count>0&&(stamp-points[0].stamp>TimeSpan.TicksPerMinute || points.Count>=120))points.RemoveAt(0);
            points.Add(new Reading{stamp=stamp,rpm=rpm});
            Invalidate();
        }
        void TextAt(Graphics g,string text,int x,int y,int size,Color ink,bool bold){
            using(var f=new Font("Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
                TextRenderer.DrawText(g,text,f,new Point(x,y),ink,TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix);
        }
        protected override void OnPaint(PaintEventArgs e){
            if(points.Count==0)return;
            var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
            var last=points[points.Count-1];
            for(int i=0;i<4;i++){
                int x=1+(i%2)*334,y=1+(i/2)*99,v=last.rpm[i];
                var accent=accents[i];
                Ink.Box(g,new Rectangle(x,y,318,86),Color.FromArgb(17,26,40),Color.FromArgb(40,59,80),14);
                TextAt(g,"风扇  0"+(i+1),x+16,y+14,13,accent,true);
                TextAt(g,v<0?"—":v.ToString("N0"),x+15,y+34,26,Ink.Light,true);
                TextAt(g,"RPM",x+111,y+49,11,low,false);
                int min=int.MaxValue,max=0;
                foreach(var row in points){int n=row.rpm[i];if(n>=0){min=Math.Min(n,min);max=Math.Max(n,max);}}
                int spread=Math.Max(300,max-min);
                using(var line=new Pen(accent,2f))
                using(var brush=new SolidBrush(accent)){
                    long time=0;PointF prev=new PointF();
                    using(var basePen=new Pen(Color.FromArgb(47,65,87),1))g.DrawLine(basePen,x+164,y+66,x+298,y+66);
                    foreach(var row in points){
                        int n=row.rpm[i];if(n<0){time=0;continue;}
                        float px=x+298-134f*(last.stamp-row.stamp)/TimeSpan.TicksPerMinute;
                        float py=y+43-40f*(n-(min+max)*.5f)/spread;
                        var p=new PointF(px,py);
                        if(time!=0&&row.stamp-time<=8*TimeSpan.TicksPerSecond)g.DrawLine(line,prev,p);
                        prev=p;time=row.stamp;
                    }
                    if(v>=0)g.FillEllipse(brush,prev.X-3,prev.Y-3,6,6);
                }
            }
        }
    }

    // Shared overview for the native controller. Draw only on a new sample or draft.
    public sealed class Trends : Control {
        struct Reading { public long time; public int cpu,gpu; }
        readonly System.Collections.Generic.List<Reading> history=new System.Collections.Generic.List<Reading>();
        readonly Color muted=Color.FromArgb(154,177,201),mint=Color.FromArgb(116,238,206),warm=Color.FromArgb(255,189,127);
        readonly string[] axes={"持续性能","散热","静音","节能","GPU 低温","CPU 低温"};
        readonly int[] effect=new int[6];
        string summary="授权调节后，可对比原厂平衡档。";
        bool comparison;
        int minutes=1;
        public Trends(){DoubleBuffered=true;BackColor=Ink.Base;TabStop=false;AccessibleName="温度趋势和性能取舍";}
        public void ToggleSpan(){minutes=6-minutes;Invalidate();}
        public int Minutes{get{return minutes;}}
        public bool MonitorOnly;
        void DrawRanges(Graphics g){
            Label(g,"温度概览",18,220,16,Ink.Light,true);
            Label(g,"近 "+minutes+" 分钟  ·  实测",Width-125,223,12,muted);
            long end=history.Count>0?history[history.Count-1].time:0;
            for(int i=0;i<=1;i++){
                int min=131,max=0,sum=0,count=0;
                foreach(var item in history){
                    if(end-item.time>TimeSpan.TicksPerMinute*minutes)continue;
                    int v=i==0?item.cpu:item.gpu;if(v<1||v>130)continue;
                    sum+=v;count++;min=Math.Min(min,v);max=Math.Max(max,v);
                }
                var ink=i==0?Ink.Blue:Ink.Violet;
                int y=270+i*84;
                Label(g,i==0?"CPU":"GPU",19,y,14,ink,true);
                if(count==0){Label(g,"等待读数",90,y,13,muted);continue;}
                Label(g,"最低 "+min+"°",88,y,13,muted);
                Label(g,"平均 "+Math.Round((double)sum/count)+"°",177,y,13,Ink.Light);
                Label(g,"最高 "+max+"°",269,y,13,muted);
                using(var p=new Pen(Ink.Edge,5)){
                    p.StartCap=p.EndCap=LineCap.Round;
                    g.DrawLine(p,22,y+40,Width-22,y+40);
                    float scale=(Width-44)/130f;
                    p.Color=ink;
                    g.DrawLine(p,22+min*scale,y+40,22+max*scale,y+40);
                    using(var b=new SolidBrush(ink))g.FillEllipse(b,18+scale*sum/count,y+36,8,8);
                }
            }
            Label(g,"根据本次采样统计，缺失数据不计入。",Width/2,438,12,muted,false,true);
        }
        public int Samples{get{return history.Count;}}
        public void ClearHistory(){history.Clear();Invalidate();}
        public void Observe(long time,int cpu,int gpu){
            if(time<=0)return;
            if(history.Count>0){
                var last=history[history.Count-1];
                if(time<=last.time)return;
                if(time-last.time<TimeSpan.TicksPerSecond)return;
            }
            while(history.Count>0 && time-history[0].time>TimeSpan.TicksPerMinute*5)history.RemoveAt(0);
            history.Add(new Reading{time=time,cpu=cpu,gpu=gpu});
            Invalidate(new Rectangle(0,0,Width,MonitorOnly?Height:200));
        }
        // Ordinal trends only. A positive value always means a more favorable outcome.
        public int[] Effect {get{return (int[])effect.Clone();}}
        public bool Comparable {get{return comparison;}}
        public void Compare(int mode,bool valid,int[] delta,string[] roles){
            comparison=valid;
            Array.Clear(effect,0,6);
            if(!valid){
                summary="缺少原厂平衡基准，暂不估算。";
            }else if(delta!=null && delta.Length>0){
                bool up=false,down=false,unknown=false;
                for(int i=0;i<delta.Length;i++){
                    int d=Math.Sign(delta[i]);if(d==0)continue;
                    up|=d>0;down|=d<0;
                    string role=i<roles.Length?roles[i]:"unknown";
                    if(role=="cpu"||role=="shared")effect[5]=d;
                    if(role=="gpu"||role=="shared")effect[4]=d;
                    if(role!="cpu"&&role!="gpu"&&role!="shared")unknown=true;
                }
                int dir=up?1:down?-1:0;
                effect[0]=dir;effect[1]=2*dir;effect[2]=-2*dir;effect[3]=-dir;
                if(unknown){effect[4]=effect[5]=0;}
                if(up&&down){comparison=false;summary="多路有升有降，需在同一负载下实测。";}
                else if(unknown)summary="风扇归属未知，芯片温度变化待测。";
                else summary=up?"散热增强，风噪变大。性能提升取决于负载。":down?"风噪或降低，高负载下温度可能上升。":"风扇增强量与平衡基准相同。";
            }else{
                switch(mode){
                    case 151: case 160:summary="原厂平衡是当前比较基准。";break;
                    case 162:Set(-1,2,-2,1,2,2);summary="优先降温，风噪可能变大。";break;
                    case 150:case 163:case 165:Set(-2,-1,2,2,1,1);summary="更安静、更省电，持续性能可能下降。";break;
                    case 152: case 161:Set(1,1,-1,-1,-1,-1);summary="适度提高性能，功耗和风噪可能上升。";break;
                    case 153:case 164:case 171:Set(2,2,-2,-2,-1,-1);summary="性能优先，风噪、功耗和发热可能上升。";break;
                    default:comparison=false;summary="当前档位的趋势待测。";break;
                }
            }
            AccessibleDescription=summary;Invalidate(new Rectangle(0,200,Width,Height-200));
        }
        void Set(params int[] values){Array.Copy(values,effect,6);}
        void Label(Graphics g,string s,int x,int y,int size,Color ink,bool bold=false,bool center=false){
            using(var f=new Font("Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel)){
                var flags=TextFormatFlags.NoPadding|TextFormatFlags.SingleLine|TextFormatFlags.NoPrefix;
                if(center)x-=TextRenderer.MeasureText(g,s,f,new Size(999,40),flags).Width/2;
                TextRenderer.DrawText(g,s,f,new Point(x,y),ink,flags);
            }
        }
        PointF[] Polygon(float radius,bool model){
            var pts=new PointF[6];
            for(int i=0;i<6;i++){
                var a=(i*60-90)*Math.PI/180;
                float r=radius+(model?effect[i]*12:0);
                pts[i]=new PointF(Width/2+(float)Math.Cos(a)*r,332+(float)Math.Sin(a)*r);
            }
            return pts;
        }
        void Trace(Graphics g,int id,Color ink,long end){
            var segment=new System.Collections.Generic.List<PointF>();
            long last=0;
            foreach(var reading in history){
                double age=(end-reading.time)/(double)TimeSpan.TicksPerSecond;
                int v=id==0?reading.cpu:reading.gpu;
                if(age>minutes*60||v<1||v>130||reading.time-last>8*TimeSpan.TicksPerSecond)
                    Ink.Plot(g,segment,ink,false,159);
                if(age>minutes*60||v<1||v>130)continue;
                segment.Add(new PointF(Width-21-(float)(age/(60*minutes)*(Width-74)),Math.Min(159,159-(v-20)*.86f)));
                last=reading.time;
            }
            Ink.Plot(g,segment,ink,end-last<=8*TimeSpan.TicksPerSecond,159);
        }
        protected override void OnPaint(PaintEventArgs e){
            var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
            var bg=Ink.Card;
            Ink.Box(g,new Rectangle(1,1,Width-3,192),bg,Ink.Edge,16);
            Label(g,"温度曲线",18,16,16,Ink.Light,true);
            Label(g,"CPU",110,19,12,Ink.Blue,true);Label(g,"GPU",151,19,12,Ink.Violet,true);
            using(var p=new Pen(Color.FromArgb(48,64,83),1)){
                p.DashStyle=DashStyle.Dash;
                for(int t=30;t<=120;t+=30){
                    int y=(int)(159-(t-20)*.86);
                    Label(g,t+"°",15,y-8,11,muted);g.DrawLine(p,53,y,Width-21,y);
                }
            }
            Label(g,minutes+" 分钟前",52,165,11,muted);Label(g,"现在",Width-45,165,11,muted);
            if(history.Count==0)Label(g,"等待读数",Width/2,97,13,muted,false,true);
            else{
                long end=history[history.Count-1].time;
                Trace(g,0,Ink.Blue,end);Trace(g,1,Ink.Violet,end);
            }
            Ink.Box(g,new Rectangle(1,206,Width-3,272),bg,Ink.Edge,16);
            if(MonitorOnly){DrawRanges(g);return;}
            Label(g,"性能取舍",18,220,16,Ink.Light,true);
            Label(g,"虚线 · 原厂平衡    彩色 · 估算",Width-180,223,12,muted);
            using(var pen=new Pen(Color.FromArgb(51,72,94),1)){
                foreach(int r in new int[]{24,48,72})g.DrawPolygon(pen,Polygon(r,false));
                foreach(var v in Polygon(72,false))g.DrawLine(pen,Width/2,332,v.X,v.Y);
                if(comparison){
                    var pts=Polygon(48,true);
                    Ink.Glow(g,Width/2,332,96,Ink.Blue,36);
                    using(var fill=new LinearGradientBrush(new Point(0,260),new Point(0,401),Color.FromArgb(95,mint),Color.FromArgb(35,Ink.Violet)))g.FillPolygon(fill,pts);
                    using(var line=new LinearGradientBrush(new Point(Width/2-60,332),new Point(Width/2+60,332),mint,Ink.Violet))
                    using(var trace=new Pen(line,2.1f)){
                        g.DrawPolygon(trace,pts);
                        foreach(var pt in pts){
                            Ink.Glow(g,pt.X,pt.Y,11,Ink.Blue,136);
                            g.FillEllipse(Brushes.Black,pt.X-4,pt.Y-4,8,8);
                            g.FillEllipse(line,pt.X-3,pt.Y-3,6,6);
                        }
                    }
                }else Label(g,"待测",Width/2,323,13,muted,false,true);
                pen.Width=1.4f;pen.Color=Color.FromArgb(175,199,221);pen.DashStyle=DashStyle.Dash;g.DrawPolygon(pen,Polygon(48,false));
            }
            for(int i=0;i<6;i++){
                int x=Width/2+new int[]{0,111,111,0,-111,-111}[i];
                int y=new int[]{241,286,363,406,363,286}[i];
                var d=comparison?effect[i]:0;
                Label(g,axes[i]+(d>0?" ↑":d<0?" ↓":""),x,y,13,d>0?mint:d<0?warm:muted,true,true);
            }
            Label(g,summary,Width/2,445,13,Ink.Light,false,true);
        }
    }

    // Presentation and draft editing only. Both temperature inputs feed the
    // same cooling assembly. No control events or timers write to firmware.
    public sealed class TwinChart : Control {
        public float Zoom=1;
        readonly System.Collections.Generic.List<long[]> samples=new System.Collections.Generic.List<long[]>();
        readonly Color soft=Color.FromArgb(154,177,201),mint=Color.FromArgb(116,230,207);
        int[] points={35,46,62,81,100,35,47,64,83,100};
        int channel,focus=2,drag=-1;
        public bool Locked {get;set;}
        public int Channel {get{return channel;}set{channel=value==1?1:0;drag=-1;Invalidate();}}
        public int[] Points {get{return (int[])points.Clone();}}
        public bool LoadPoints(int[] values){
            if(values==null||values.Length!=10||Locked)return false;
            for(int i=0;i<10;i++){
                if(values[i]<35||values[i]>100||(i%5>0&&values[i]<values[i-1])||(i%5==4&&values[i]<90))return false;
            }
            points=(int[])values.Clone();Invalidate();return true;
        }
        public TwinChart(){
            DoubleBuffered=true;BackColor=Ink.Base;TabStop=true;
            AccessibleName="共享双风扇曲线，左右选择温度点，上下调节增强量";
        }
        public void ClearHistory(){samples.Clear();Invalidate();}
        public void Observe(long time,int cpu,int gpu){
            if(time<=0)return;
            if(samples.Count>0){
                long last=samples[samples.Count-1][0];
                if(time==last)return;
                if(time<last)samples.Clear();
            }
            while(samples.Count>0&&(time-samples[0][0]>TimeSpan.TicksPerMinute||samples.Count>120))samples.RemoveAt(0);
            samples.Add(new long[]{time,cpu,gpu});Invalidate();
        }
        void TextAt(Graphics g,string s,int x,int y,int px,Color c,bool bold=false,bool center=false){
            using(var font=new Font("Microsoft YaHei UI",px,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
            using(var b=new SolidBrush(c)){
                float dx=center?g.MeasureString(s,font).Width/2:0;
                g.DrawString(s,font,b,x-dx,y);
            }
        }
        const int Offset=80;
        int X(int i){return 54+80*i;}
        int Y(int v){return 530-(v-35)*2;}
        int Temp(int i){return (channel==0?45:38)+10*i;}
        int Hit(int x,int y){
            x=(int)Math.Round(x/Zoom);y=Offset+(int)Math.Round(y/Zoom);
            for(int i=0;i<5;i++)if(Math.Abs(x-X(i))<21&&Math.Abs(y-Y(points[channel*5+i]))<23)return i;
            return -1;
        }
        void Edit(int v){
            if(Locked)return;
            int k=channel*5+focus;
            int min=focus==0?35:points[k-1],max=focus==4?100:points[k+1];
            points[k]=Math.Max(focus==4?Math.Max(90,min):min,Math.Min(max,v));
            AccessibleDescription=(channel==0?"CPU ":"GPU ")+Temp(focus)+" °C  "+points[k]+"%";
            Invalidate();
        }
        protected override bool IsInputKey(Keys key){
            Keys k=key&Keys.KeyCode;
            return k==Keys.Up||k==Keys.Down||k==Keys.Left||k==Keys.Right||base.IsInputKey(key);
        }
        protected override void OnKeyDown(KeyEventArgs e){
            if(!Locked){
                if(e.KeyCode==Keys.Left)focus=Math.Max(0,focus-1);
                else if(e.KeyCode==Keys.Right)focus=Math.Min(4,focus+1);
                else if(e.KeyCode==Keys.Up||e.KeyCode==Keys.Down)Edit(points[5*channel+focus]+(e.KeyCode==Keys.Up?1:-1));
                else {base.OnKeyDown(e);return;}
                e.Handled=true;Invalidate();
            }
            base.OnKeyDown(e);
        }
        protected override void OnMouseDown(MouseEventArgs e){
            base.OnMouseDown(e);
            if(Locked||e.Button!=MouseButtons.Left)return;
            drag=Hit(e.X,e.Y);if(drag<0)return;
            Focus();focus=drag;Capture=true;Invalidate();
        }
        protected override void OnMouseCaptureChanged(EventArgs e){drag=-1;Invalidate();base.OnMouseCaptureChanged(e);}
        protected override void OnMouseUp(MouseEventArgs e){Capture=false;drag=-1;base.OnMouseUp(e);}
        protected override void OnMouseMove(MouseEventArgs e){
            Cursor=!Locked&&(drag>=0||Hit(e.X,e.Y)>=0)?Cursors.SizeNS:Cursors.Default;
            if(drag>=0&&Capture)Edit(35+(530-Offset-(int)Math.Round(e.Y/Zoom))/2);
            base.OnMouseMove(e);
        }
        protected override void OnLostFocus(EventArgs e){Invalidate();base.OnLostFocus(e);}
        protected override void OnPaint(PaintEventArgs e){
            Graphics g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
            g.ScaleTransform(Zoom,Zoom);
            g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
            Color accent=channel==0?Ink.Blue:Ink.Violet;
            g.TranslateTransform(0,-Offset);
            Ink.Box(g,new Rectangle(1,81,418,206),Ink.Card,Ink.Edge,19);
            Ink.Box(g,new Rectangle(1,303,418,358),Ink.Card,Ink.Edge,19);
            long[] last=samples.Count==0?null:samples[samples.Count-1];
            TextAt(g,"近 60 秒",339,100,12,soft);
            for(int j=0;j<4;j++){
                int y=163+30*j;
                TextAt(g,(100-j*25)+"°",16,y-8,11,soft);
                using(var pen=new Pen(Color.FromArgb(135,Ink.Edge))){pen.DashPattern=new[]{3f,5f};g.DrawLine(pen,53,y,393,y);}
            }
            for(int i=0;i<2;i++){
                Color color=i==0?Ink.Blue:Ink.Violet;
                int x=24+151*i;
                using(var b=new SolidBrush(color))g.FillEllipse(b,x,105,8,8);
                TextAt(g,i==0?"CPU 温度":"GPU 温度",x+13,98,13,soft);
                string v=last!=null&&last[1+i]>0?last[1+i].ToString():"—";
                using(var f=new Font("Bahnschrift",33,GraphicsUnit.Pixel)){
                    g.DrawString(v,f,Brushes.White,x-3,117);
                    TextAt(g,"°C",x+(int)g.MeasureString(v,f).Width-4,121,16,color);
                }
                if(last==null)continue;
                var segment=new System.Collections.Generic.List<PointF>();long at=0;
                foreach(var s in samples){
                    long t=s[1+i];
                    if(t<=0||s[0]-at>5*TimeSpan.TicksPerSecond)Ink.Plot(g,segment,color,false,253);
                    if(t<=0)continue;
                    segment.Add(new PointF(393f-340f*(last[0]-s[0])/TimeSpan.TicksPerMinute,Math.Max(157,Math.Min(253,253-(t-25)*1.2f))));
                    at=s[0];
                }
                Ink.Plot(g,segment,color,true,253);
            }
            if(last==null)TextAt(g,"等待读取温度",212,195,14,soft,false,true);
            TextAt(g,"60 秒前",51,259,11,soft);TextAt(g,"30 秒前",201,259,11,soft);TextAt(g,"现在",367,259,11,soft);
            TextAt(g,"智能曲线",19,320,18,Ink.Light,true);
            TextAt(g,Locked?"当前曲线已锁定":"上下拖动圆点，调整增强量",20,351,13,soft);
            var path=new Point[5];
            for(int i=0;i<5;i++)path[i]=new Point(X(i),Y(points[5*channel+i]));
            foreach(int v in new int[]{35,50,75,100}){
                int y=Y(v);
                TextAt(g,v+"%",12,y-8,11,soft);
                using(var p=new Pen(Color.FromArgb(180,Ink.Edge))){p.DashPattern=new[]{3f,4f};g.DrawLine(p,50,y,381,y);}
            }
            using(var area=new GraphicsPath())
            using(var fill=new LinearGradientBrush(new Rectangle(0,395,1,140),Color.FromArgb(77,accent),Color.FromArgb(4,accent),90f))
            using(var pen=new Pen(accent,2.4f)){
                area.AddLines(path);area.AddLine(X(4),530,X(0),530);area.CloseFigure();
                g.FillPath(fill,area);g.DrawLines(pen,path);
                for(int i=0;i<5;i++){
                    int x=path[i].X,y=path[i].Y;
                    Ink.Glow(g,x,y,17,accent,111);
                    if(Focused&&focus==i&&!Locked)g.DrawEllipse(pen,x-11,y-11,22,22);
                    using(var b=new SolidBrush(Ink.Panel))g.FillEllipse(b,x-6,y-6,12,12);
                    g.DrawEllipse(pen,x-6,y-6,12,12);
                    TextAt(g,points[channel*5+i]+"%",x,y-31,13,accent,true,true);
                    TextAt(g,Temp(i)+"°",x,540,13,soft,false,true);
                }
            }
            TextAt(g,"两颗风扇同步响应 CPU 和 GPU 中较高的散热需求",20,572,13,mint);
        }
    }

    public sealed class Deck : Panel {
        readonly Bitmap[] turbines=new Bitmap[2];
        public Bitmap Mark;
        // The large frames in YMCC.ico are PNGs. Decode the embedded PNG
        // directly; .NET Framework Icon.ToBitmap can read a compressed frame
        // as raw pixels, and drawing a small HICON loses the facial detail.
        public void LoadPortrait(string file){
            byte[] bytes=System.IO.File.ReadAllBytes(file);
            int count=BitConverter.ToUInt16(bytes,4);
            for(int i=count-1;i>=0;i--){
                int pos=6+16*i;
                if(pos+16>bytes.Length||bytes[pos]!=0||bytes[pos+1]!=0)continue;
                int offset=BitConverter.ToInt32(bytes,pos+12),len=BitConverter.ToInt32(bytes,pos+8);
                if(offset<0||len<24||offset>bytes.Length-len||bytes[offset]!=137)continue;
                using(var stream=new System.IO.MemoryStream(bytes,offset,len,false))
                using(var original=Image.FromStream(stream)){
                    if(original.Width!=256||original.Height!=256)continue;
                    Mark=new Bitmap(original);return;
                }
            }
            throw new InvalidOperationException("Missing YMCC portrait");
        }
        public float Zoom=1;
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        // Only opt the fan window into native DPI. The QR host shares our
        // thread, so restore its context immediately after creating the HWND.
        public static float NativeScale(Form window){
            IntPtr old=IntPtr.Zero;
            try{
                old=SetThreadDpiAwarenessContext(new IntPtr(-2));
                using(Graphics g=Graphics.FromHwnd(window.Handle)){
                    Rectangle area=Screen.FromHandle(window.Handle).WorkingArea;
                    float fit=Math.Min((area.Width-40)/1132f,(area.Height-78)/738f);
                    return Math.Max(1f,Math.Min(g.DpiX/96f,(float)Math.Floor(fit*8)/8f));
                }
            }catch(EntryPointNotFoundException){return 1f;}
            finally{if(old!=IntPtr.Zero)SetThreadDpiAwarenessContext(old);}
        }
        public int EditTop;
        public bool SharedPair;
        public bool Compact, Adjusting, Verifying, Running;
        public Trends Impact;
        string operation="";
        public string Operation {
            get{return operation;}
            set{if(operation!=value){operation=value;Invalidate();}}
        }
        Bitmap backdrop;
        public string Section;
        public Deck(){
            DoubleBuffered=true;BackColor=Ink.Base;
            turbines[0]=Rotor(Ink.Blue);turbines[1]=Rotor(Ink.Violet);
        }
        protected override void Dispose(bool disposing){
            if(disposing && backdrop!=null){backdrop.Dispose();backdrop=null;}
            if(disposing && Mark!=null){Mark.Dispose();Mark=null;}
            if(disposing)foreach(var bmp in turbines)if(bmp!=null)bmp.Dispose();
            base.Dispose(disposing);
        }
        // Render just once at double resolution. No motor animation or per-frame allocations.
        static Bitmap Rotor(Color c){
            var bmp=new Bitmap(288,288);
            using(var g=Graphics.FromImage(bmp)){
                g.SmoothingMode=SmoothingMode.AntiAlias;g.TranslateTransform(144,144);g.ScaleTransform(1.2f,1.2f);
                using(var p=new Pen(Color.FromArgb(115,c),1.2f)){
                    for(int i=0;i<120;i++){g.DrawLine(p,0,-110,0,-106);g.RotateTransform(3);}
                    g.DrawEllipse(p,-102,-102,204,204);
                    p.Color=Color.FromArgb(204,c);p.Width=3;
                    for(int i=0;i<8;i++)g.DrawArc(p,-97,-97,194,194,45*i+3,38);
                    using(var bg=new SolidBrush(Color.FromArgb(6,14,26)))g.FillEllipse(bg,-92,-92,184,184);
                    p.Width=1.3f;g.DrawEllipse(p,-92,-92,184,184);
                }
                using(var blade=new GraphicsPath())
                using(var b=new LinearGradientBrush(new Point(-12,-40),new Point(20,-48),Color.Black,c))
                using(var p=new Pen(Color.FromArgb(6,13,23),1)){
                    blade.AddBezier(-5,-32,-18,-47,-13,-70,13,-83);
                    blade.AddLine(13,-83,20,-82);
                    blade.AddBezier(20,-82,-3,-63,-8,-48,0,-32);
                    blade.CloseFigure();
                    b.InterpolationColors=new ColorBlend{Positions=new float[]{0f,.32f,.6f,1f},Colors=new Color[]{
                        Color.FromArgb(16,31,49),Color.FromArgb(116,c),Color.FromArgb(220,c),Color.FromArgb(49,c)}};
                    for(int i=0;i<40;i++){g.FillPath(b,blade);g.DrawPath(p,blade);g.RotateTransform(9);}
                    using(var hub=new SolidBrush(Color.FromArgb(12,23,37)))g.FillEllipse(hub,-34,-34,68,68);
                    p.Color=Color.FromArgb(130,c);
                    g.DrawEllipse(p,-34,-34,68,68);
                    for(int i=0;i<8;i++)g.DrawArc(p,-22,-22,44,44,45*i+3,32);
                    using(var dot=new SolidBrush(c))g.FillEllipse(dot,-6,-6,12,12);
                    g.FillEllipse(Brushes.White,-3,-3,6,6);
                }
            }
            return bmp;
        }
        void Caption(Graphics g,string text,int x,int y,int size,Color color,bool heavy){
            using(var font=new Font("Microsoft YaHei UI",size,heavy?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
            using(var brush=new SolidBrush(color))g.DrawString(text,font,brush,x,y);
        }
        // Cache the ornamental wave and impellers at the actual display scale.
        Bitmap Banner(){
            if(backdrop!=null)return backdrop;
            backdrop=new Bitmap((int)Math.Ceiling(654*Zoom),(int)Math.Ceiling(208*Zoom));
            using(var g=Graphics.FromImage(backdrop)){
                g.ScaleTransform(Zoom,Zoom);
                g.SmoothingMode=SmoothingMode.AntiAlias;
                var rect=new Rectangle(1,1,651,206);
                using(var frame=Ink.Shape(rect,19))
                using(var field=new LinearGradientBrush(rect,Color.FromArgb(15,38,57),Color.FromArgb(29,25,57),6f))
                using(var border=new Pen(Color.FromArgb(54,80,107))){
                    g.FillPath(field,frame);g.SetClip(frame);
                    Ink.Glow(g,380,86,178,Ink.Blue,69);
                    Ink.Glow(g,558,83,164,Ink.Violet,77);
                    var points=new PointF[164];
                    using(var wave=new LinearGradientBrush(new Point(0,0),new Point(652,0),Ink.Mint,Ink.Violet)){
                        wave.InterpolationColors=new ColorBlend{
                            Positions=new[]{0f,.28f,.445f,.73f,1f},
                            Colors=new[]{Color.FromArgb(0,Ink.Mint),Color.FromArgb(0,Ink.Mint),Color.FromArgb(112,Ink.Blue),Color.FromArgb(108,113,125,255),Color.FromArgb(148,217,140,255)}};
                        using(var pen=new Pen(wave,.86f)){
                            for(int i=0;i<28;i++){
                                for(int k=0;k<points.Length;k++){
                                    float x=k*4;
                                    points[k]=new PointF(x,(float)(74+i*2.3+35*Math.Sin(x*.019+i*.073)+17*Math.Cos(x*.032-i*.026)));
                                }
                                g.DrawLines(pen,points);
                            }
                        }
                    }
                    g.ResetClip();g.DrawPath(border,frame);
                }
                g.InterpolationMode=InterpolationMode.HighQualityBicubic;
                for(int i=0;i<2;i++)g.DrawImage(turbines[i],291+i*173,3,168,168);
            }
            return backdrop;
        }
        static PointF Axis(int i,float radius){
            double a=Math.PI*i/3;
            return new PointF((float)(501+radius*Math.Sin(a)),(float)(452-radius*Math.Cos(a)));
        }
        void Radar(Graphics g){
            bool valid=Impact!=null&&Impact.Comparable;
            var values=valid?Impact.Effect:new int[6];
            var outline=new PointF[6];var shape=new PointF[6];
            Ink.Glow(g,501,452,117,Ink.Blue,32);
            using(var grid=new Pen(Color.FromArgb(61,126,175,212))){
                for(int j=1;j<=3;j++){
                    for(int i=0;i<6;i++)outline[i]=Axis(i,24*j);
                    g.DrawPolygon(grid,outline);
                }
                for(int i=0;i<6;i++){
                    g.DrawLine(grid,Axis(i,0),Axis(i,72));
                    outline[i]=Axis(i,48);shape[i]=Axis(i,48+11*values[i]);
                }
                grid.Color=Color.FromArgb(170,Ink.Muted);grid.DashPattern=new[]{3f,4f};
                g.DrawPolygon(grid,outline);
            }
            if(valid){
                using(var gradient=new LinearGradientBrush(new Point(436,452),new Point(567,452),Ink.Mint,Ink.Violet))
                using(var fill=new LinearGradientBrush(new Point(426,436),new Point(568,482),Color.FromArgb(82,Ink.Mint),Color.FromArgb(69,Ink.Violet)))
                using(var stroke=new Pen(gradient,2.2f)){
                    g.FillPolygon(fill,shape);g.DrawPolygon(stroke,shape);
                    foreach(var pt in shape){
                        Ink.Glow(g,pt.X,pt.Y,11,Ink.Blue,128);
                        g.FillEllipse(Brushes.Black,pt.X-4.4f,pt.Y-4.4f,9,9);
                        g.FillEllipse(gradient,pt.X-3,pt.Y-3,6,6);
                    }
                }
            }
            string[] labels={"持续性能","散热能力","静音","节能","GPU 低温","CPU 低温"};
            for(int i=0;i<6;i++){
                int x=i==0||i==3?501:i<3?610:392;
                int y=i==0?370:i==3?533:i==1||i==5?411:493;
                string delta=!valid?"":values[i]>0?(i==0?" 或升":" ↑"):values[i]<0?(i==0?" 或降":" ↓"):"";
                Ink.Type(g,labels[i]+delta,x,y,13,!valid?Ink.Muted:values[i]>0?Ink.Mint:values[i]<0?Color.FromArgb(255,189,127):Ink.Light);
            }
        }
        void PaintPair(Graphics g){
            if(!Compact){
                using(var p=new Pen(Ink.Edge))g.DrawLine(p,218,22,218,54);
                Caption(g,"散热与性能",241,22,21,Ink.Light,true);
            }
            g.DrawImage(Banner(),new Rectangle(23,80,654,208));
            Caption(g,"星刃 A15",44,97,28,Ink.Light,true);
            Caption(g,"DA15260   ·   共享双风扇",46,143,14,Ink.Muted,false);
            Ink.Glow(g,56,191,11,Ink.Mint,103);
            using(var dot=new SolidBrush(Ink.Mint))g.FillEllipse(dot,52,187,8,8);
            Caption(g,operation,68,179,15,Ink.Mint,true);
            for(int i=0;i<2;i++){
                int x=397+i*173;
                Ink.Type(g,"0"+(i+1),x-58,260,14,i==0?Ink.Blue:Ink.Violet,true);
                Ink.Type(g,speeds[i],x+12,260,16,Ink.Light,false,true);
            }
            Ink.Box(g,new Rectangle(24,303,651,358),Ink.Card,Ink.Edge,19);
            Caption(g,Running?"曲线增强量":Adjusting?"风扇增强":Verifying?"功能验证":"风扇控制",43,321,18,Ink.Light,true);
            Caption(g,"性能取舍",348,321,18,Ink.Light,true);
            Caption(g,Impact!=null&&Impact.Comparable?"虚线为平衡  ·  趋势估算":"暂无可比数据",506,326,12,Ink.Muted,false);
            using(var p=new Pen(Color.FromArgb(36,53,73))){
                g.DrawLine(p,326,324,326,543);
                g.DrawLine(p,46,556,651,556);
            }
            Radar(g);
            if(!Adjusting){
                Caption(g,Verifying?"验证前的准备":"双扇联动",44,573,15,Ink.Light,true);
                Caption(g,Verifying?"接上电源，回到原厂平衡，等机器空闲后再验证。G 模式可单独验证。":
                    "两颗风扇共用一套散热系统。验证通过后，可分别调节增强量，或按温度同步调节。",44,608,13,Ink.Muted,false);
            }
            if(EditTop>0){
                Ink.Box(g,new Rectangle(242,EditTop,193,35),Ink.Panel,Ink.Edge,9);
                Caption(g,"模式名",251,EditTop+8,12,Ink.Muted,false);
            }
        }
        public void Readout(int i,string temp,string speed){
            if(temps[i]==temp && speeds[i]==speed)return;
            temps[i]=temp;speeds[i]=speed;
            Invalidate(Rectangle.Ceiling(new RectangleF((SharedPair?23:26+i*334)*Zoom,(SharedPair?80:136)*Zoom,(SharedPair?655:318)*Zoom,(SharedPair?208:160)*Zoom)));
            if(SharedPair){AccessibleDescription="CPU "+temps[0]+" °C  GPU "+temps[1]+" °C  共享风扇 1 "+speeds[0]+"  共享风扇 2 "+speeds[1];return;}
            AccessibleDescription="CPU "+temps[0]+" °C "+speeds[0]+"   GPU "+temps[1]+" °C "+speeds[1];
        }
        readonly string[] temps={"—","—"},speeds={"",""};
        protected override void OnPaint(PaintEventArgs e){
            base.OnPaint(e);
            var g=e.Graphics;
            g.SmoothingMode=SmoothingMode.AntiAlias;
            g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
            g.ScaleTransform(Zoom,Zoom);
            if(Mark!=null){
                g.InterpolationMode=InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode=PixelOffsetMode.HighQuality;
                g.DrawImage(Mark,new Rectangle(25,13,52,52),0,0,Mark.Width,Mark.Height,GraphicsUnit.Pixel);
                g.PixelOffsetMode=PixelOffsetMode.Default;
            }
            using(var p=new Pen(Ink.Panel,1)){
                if(!SharedPair)g.DrawLine(p,26,76,678,76);
                int foot=(int)(Height/Zoom)-70;
                if(!SharedPair)g.DrawLine(p,26,foot,678,foot);
            }
            // Same wordmark as the embedded mobile header.
            var word=g.Save();
            g.TranslateTransform(88,18);
            using(var brush=new SolidBrush(Ink.Light)){
                g.FillPolygon(brush,new Point[]{new Point(0,0),new Point(6,0),new Point(12,8),new Point(19,0),new Point(25,0),new Point(15,11),new Point(15,17),new Point(10,17),new Point(10,11)});
                g.FillPolygon(brush,new Point[]{new Point(28,17),new Point(28,0),new Point(34,0),new Point(43,11),new Point(52,0),new Point(58,0),new Point(58,17),new Point(53,17),new Point(53,6),new Point(44,17),new Point(42,17),new Point(33,6),new Point(33,17)});
                for(int i=0;i<2;i++){
                    g.FillPolygon(brush,new Point[]{new Point(82,0),new Point(82,4),new Point(68,4),new Point(66,6),new Point(66,11),new Point(68,13),new Point(82,13),new Point(82,17),new Point(65,17),new Point(61,13),new Point(61,4),new Point(65,0)});
                    g.TranslateTransform(25,0);
                }
            }
            g.Restore(word);
            if(SharedPair){PaintPair(g);return;}
            Caption(g,"散热与性能",23,89,23,Ink.Light,true);
            for(int i=0;i<2;i++){
                int x=26+i*334;
                Color accent=i==0?Ink.Blue:Ink.Violet;
                using(var path=Ink.Shape(new Rectangle(x,137,318,157),18))
                using(var b=new LinearGradientBrush(new Point(x,137),new Point(x+322,305),
                    i==0?Color.FromArgb(16,48,67):Color.FromArgb(44,34,77),Color.FromArgb(17,23,34)))
                using(var p=new Pen(Color.FromArgb(53,accent))){
                    g.FillPath(b,path);g.DrawPath(p,path);
                }
                g.InterpolationMode=InterpolationMode.HighQualityBicubic;
                Ink.Glow(g,x+83,216,77,accent,109);
                g.DrawImage(turbines[i],x+5,144,144,144);
                Caption(g,i==0?"CPU":"GPU",x+165,159,15,accent,true);
                using(var f=new Font("Bahnschrift",45,FontStyle.Regular,GraphicsUnit.Pixel)){
                    using(var ink=new SolidBrush(Ink.Light))g.DrawString(temps[i],f,ink,x+160,182);
                    int width=(int)g.MeasureString(temps[i],f,150,StringFormat.GenericTypographic).Width;
                    Caption(g,"°C",x+169+width,188,18,accent,false);
                }
                Caption(g,speeds[i],x+165,247,15,Color.FromArgb(201,217,238),false);
            }
            if(!String.IsNullOrEmpty(Section))Caption(g,Section,24,318,17,Ink.Light,true);
            if(EditTop>0){
                Ink.Box(g,new Rectangle(237,EditTop,193,36),Ink.Panel,Ink.Edge,9);
                Caption(g,"模式名",247,EditTop+9,12,Color.FromArgb(151,173,192),false);
            }
        }
    }
}
