using System;
using System.Drawing;
using System.Runtime.InteropServices;
namespace Ymcc {
    public static class Cinema {
        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd,IntPtr dc);
        [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr dc,int mode);
        [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr dst,int x,int y,int w,int h,IntPtr src,int sx,int sy,int sw,int sh,uint rop);
        public static int[][] Sample(Rectangle screen,int[][] previous){
            using(var image=new Bitmap(120,72,System.Drawing.Imaging.PixelFormat.Format24bppRgb)){
                using(var g=Graphics.FromImage(image)){
                    IntPtr src=GetDC(IntPtr.Zero);
                    if(src==IntPtr.Zero)throw new InvalidOperationException("无法读取主屏");
                    try {
                        IntPtr dst=g.GetHdc();
                        try {
                            SetStretchBltMode(dst,3);
                            if(!StretchBlt(dst,0,0,120,72,src,screen.X,screen.Y,screen.Width,screen.Height,0x00CC0020))
                                throw new InvalidOperationException("主屏取色失败");
                        } finally {g.ReleaseHdc(dst);}
                    } finally {ReleaseDC(IntPtr.Zero,src);}
                }
                return Palette(image,previous);
            }
        }
        // Six columns x three rows. Remove letterbox bars, retain true dark scenes.
        public static int[][] Palette(Bitmap image,int[][] previous){
            int top=0,bottom=image.Height;
            for(int i=0;i<image.Height/4;i++){
                int lit=0;
                for(int x=0;x<image.Width;x+=3){
                    var a=image.GetPixel(x,i);var b=image.GetPixel(x,image.Height-1-i);
                    if(a.R+a.G+a.B>40 || b.R+b.G+b.B>40)lit++;
                }
                if(lit>image.Width/30)break;
                top++;bottom--;
            }
            var result=new int[18][];
            for(int i=0;i<18;i++){
                double r=0,g=0,b=0,total=0;
                for(int y=top+i/6*(bottom-top)/3;y<top+(i/6+1)*(bottom-top)/3;y++)
                for(int x=i%6*image.Width/6;x<(i%6+1)*image.Width/6;x++){
                    var p=image.GetPixel(x,y);
                    double weight=1+(Math.Max(p.R,Math.Max(p.G,p.B))-Math.Min(p.R,Math.Min(p.G,p.B)))/64.0;
                    total+=weight;r+=weight*p.R;g+=weight*p.G;b+=weight*p.B;
                }
                double gray=(r+g+b)/(3*total);
                double[] color={r/total,g/total,b/total};
                result[i]=new int[3];
                for(int c=0;c<3;c++){
                    double v=gray<5?0:Math.Min(230,Math.Max(0,gray+(color[c]-gray)*1.32));
                    if(previous!=null){
                        int last=previous[i][c];
                        v=Math.Abs(v-last)<4?(v<4?0:last):last+.52*(v-last);
                    }
                    result[i][c]=(int)Math.Round(v);
                }
            }
            return result;
        }
    }
}

