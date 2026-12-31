using System;
using System.Collections;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
namespace Ymcc {
  public abstract class LampSurface {
    public abstract int[] At(double x,double y);
    public virtual int[] Mouse(){return At(1,.5);}
    public string External(int id){
      // AW510K has eight IDs per column, numbered from right to left.
      int[] c=At(1-(id/8)/22.0,Math.Min(5,id%8)/5.0);
      return Hex(c);
    }
    protected static string Hex(int[] c){
      return String.Format("#{0:X2}{1:X2}{2:X2}",c[0],c[1],c[2]);
    }
  }

  // Screen samples are real RGB values. Preserve neutral and dark scenes.
  public sealed class Surface : LampSurface {
    readonly int[][] pixels;
    public Surface(int[][] colors){
      if(colors.Length!=18)throw new ArgumentException("palette");
      pixels=colors;
    }
    public override int[] At(double x,double y){
      double u=Math.Max(0,Math.Min(5,x*5)),v=Math.Max(0,Math.Min(2,y*2));
      int a=Math.Min(4,(int)u),b=Math.Min(1,(int)v)*6;
      double h=u-a,t=v-b/6;
      int[] color=new int[3];
      for(int c=0;c<3;c++){
        double top=pixels[a+b][c]*(1-h)+pixels[a+b+1][c]*h;
        double bottom=pixels[a+b+6][c]*(1-h)+pixels[a+b+7][c]*h;
        color[c]=(int)Math.Round(top*(1-t)+bottom*t);
      }
      return color;
    }
  }

  // Each column always represents the same part of the spectrum. Only its
  // height changes. A single, independent colour clock spans every device.
  sealed class VerticalSpectrum {
    const int Count=16;
    readonly double[] levels=new double[Count],peaks=new double[Count],means=new double[Count];
    public readonly int[] Heights=new int[24];
    public double Activity {get;private set;}
    public double Accent {get;private set;}
    double mixPeak,lastSound=-1;
    public void Push(double now,double dt,int[] raw){
      double decay=Math.Exp(-dt/1.7),release=Math.Exp(-dt/.100);
      double follow=1-Math.Exp(-dt/.48);
      mixPeak*=decay;
      for(int i=0;i<Count;i++)mixPeak=Math.Max(mixPeak,raw[i+6]);
      double floor=Math.Max(46,mixPeak*.045);
      double bass=0,highest=0;
      for(int i=0;i<Count;i++){
        double level=raw[i+6];
        peaks[i]=Math.Max(level,peaks[i]*decay);
        // Adapt independently so treble can reach the top row even when
        // the bass is loud. Limit gain on near-silence and spectral leakage.
        double reference=Math.Max(floor,peaks[i]);
        double relative=level/reference;
        double onset=(level-means[i])/reference;
        double target=Math.Min(1,Math.Max(0,.80*Math.Pow(relative,.74)+.85*onset-.07));
        means[i]+=(level-means[i])*follow;
        levels[i]=Math.Max(target,levels[i]*release);
        if(levels[i]<.015)levels[i]=0;
        highest=Math.Max(highest,levels[i]);
        if(i<3)bass=Math.Max(bass,levels[i]);
      }
      if(highest>.04)lastSound=now;
      // Leave the idle rainbow alone between tracks. Brief rests in music
      // should drop the bars to the baseline, not relight the entire board.
      Activity=lastSound<0?0:Math.Exp(-Math.Max(0,now-lastSound-.35)/.45);
      Accent=Math.Max(.72*bass+.28*highest,Accent*Math.Exp(-dt/.155));
      for(int i=0;i<Heights.Length;i++)
        Heights[i]=(int)Math.Round(100*At(i/(Heights.Length-1.0)));
    }
    public double At(double x){
      double u=Math.Min(1,Math.Max(0,x))*(Count-1);
      int i=Math.Min(Count-2,(int)u);
      double t=u-i;
      return levels[i]+t*t*(3-2*t)*(levels[i+1]-levels[i]);
    }
  }

  // One clock and one six-band envelope for all lamps. Interpolate energy,
  // never RGB: even between two notes the dimmest channel stays at zero.
  public sealed class RainbowSpectrum : LampSurface {
    readonly VerticalSpectrum trace;
    public RainbowSpectrum():this(false){}
    public RainbowSpectrum(bool waveform){if(waveform)trace=new VerticalSpectrum();}
    public int[] Heights {get{return trace==null?null:trace.Heights;}}
    readonly double[] power=new double[6];
    public readonly int[] Bands=new int[6];
    public readonly string[] Colors=new string[6];
    double last=-1,phase,reference=.42,bassFloor,kick,peak;
    public int Beat { get {return (int)Math.Round(100*kick);} }
    static double Unit(double x){return Math.Min(1,Math.Max(0,x));}
    public int Advance(int[] raw,double seconds){
      if(raw.Length!=(trace==null?6:22))throw new ArgumentException("bands");
      bool first=last<0;
      // Don't race through missed frames after a blocking hardware write.
      double elapsed=first?0:Math.Max(0,seconds-last);
      double dt=Math.Min(.25,elapsed);
      last=seconds;
      reference=Math.Max(.42,reference*Math.Exp(-dt/2.5));
      for(int i=0;i<6;i++)reference=Math.Max(reference,raw[i]*.001);
      double low=Unit(Math.Max(raw[0],raw[1]*.65)*.001/reference);
      kick=Math.Max(kick*Math.Exp(-dt/.18),Unit((low-bassFloor-.05)*2.2));
      bassFloor+=(low-bassFloor)*(first?1:1-Math.Exp(-dt/.24));
      peak=0;
      for(int i=0;i<6;i++){
        double target=Unit(raw[i]*.001/reference);
        double tau=target>power[i] ? .046 : .20;
        power[i]+=(target-power[i])*(first?1:1-Math.Exp(-dt/tau));
        if(power[i]<.004)power[i]=0;
        Bands[i]=(int)Math.Round(power[i]*100);
        peak=Math.Max(peak,power[i]);
      }
      // Increasing hue moves the pattern from right to left, like the built-in wave.
      phase=(phase+dt*(trace==null ? .84+.34*peak+1.15*kick : .60))%6;
      if(trace!=null)trace.Push(seconds,elapsed,raw);
      for(int i=0;i<6;i++)Colors[i]=Hex(trace==null?At(i/5.0,1):Wheel(phase+i,1));
      return (int)Math.Round(100*peak);
    }
    static int[] Wheel(double hue,double value){
      double h=hue%6;
      int sector=(int)h,top=(int)Math.Round(255*Unit(value));
      int rise=(int)Math.Round(top*(h-sector)),fall=top-rise;
      switch(sector){
        case 0:return new[]{top,rise,0};
        case 1:return new[]{fall,top,0};
        case 2:return new[]{0,top,rise};
        case 3:return new[]{0,fall,top};
        case 4:return new[]{rise,0,top};
        default:return new[]{top,0,fall};
      }
    }
    public override int[] At(double x,double y){
      double u=Unit(x)*5;
      if(trace!=null){
        // Fill from the bottom through all six rows. Blend only at the
        // moving edge, keeping the illuminated portion fully saturated.
        double h=trace.At(x),row=(1-Unit(y))*5;
        double t=Unit((6*h-row+.12)/1.12);
        double baseLight=.065+.14*Math.Max(0,1-row);
        double light=baseLight+(.88+.12*h-baseLight)*t*t*(3-2*t);
        return Wheel(phase+u,.48+(light-.48)*trace.Activity);
      }
      int i=Math.Min(4,(int)u);
      double p=power[i]+(power[i+1]-power[i])*(u-i);
      // A continuous rainbow remains under the rising spectral highlights.
      double edge=Unit((p+Unit(y)-.74)*2.8);
      double lift=Math.Sqrt(p)*(.11+.17*edge*edge*(3-2*edge));
      return Wheel(phase+u,.64+lift+.16*kick);
    }
    // Single-zone mouse tracks the right edge. Bass and overall energy change
    // brightness without switching hue when the dominant instrument changes.
    public int[] Strip(double x){
      if(trace==null)return At(x,1);
      return Wheel(phase+5*Unit(x),.64+.24*trace.Accent);
    }
    public override int[] Mouse(){
      if(trace!=null)return Wheel(phase+5,.55+.45*trace.Accent);
      return Wheel(phase+5,.64+.16*Math.Sqrt(peak)+.24*kick);
    }
  }

  // AW510K 04f2:1830. Volatile per-key colors only. Packet format reference:
  // T-Troll/alienfx-tools AlienRGB_SDK API_V8 SetMultiAction, AddV8DataBlock.
  public sealed class KeyBatch {
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr sa,uint creation,uint flags,IntPtr template);
    [DllImport("hid.dll")] static extern bool HidD_SetFeature(SafeFileHandle h,byte[] bytes,int size);
    [DllImport("kernel32.dll")] static extern bool WriteFile(SafeFileHandle h,byte[] data,int len,out int written,IntPtr ov);
    volatile bool cancelled;
    readonly Task<bool> task;
    public bool Done { get{return task.IsCompleted;} }
    public bool Ok { get{return task.Status==TaskStatus.RanToCompletion&&task.Result;} }
    public void Cancel(){cancelled=true;}
    public void Stop(){Cancel();task.Wait(200);}
    public static byte[][] Pack(IDictionary colors){
      int n=colors.Count;
      if(n<1||n>106)throw new ArgumentException("count");
      var reports=new byte[1+(n+3)/4][];
      for(int k=0;k<reports.Length;k++){
        var p=reports[k]=new byte[65];
        p[0]=1;p[1]=14;p[2]=(byte)(k==0?n:1);p[4]=(byte)Math.Max(1,k);
      }
      int i=0;
      foreach(DictionaryEntry pair in colors){
        int id=Convert.ToInt32(pair.Key);
        if(id<1||id>181)throw new ArgumentException("id");
        int rgb=Convert.ToInt32(((string)pair.Value).Substring(1),16);
        byte[] p=reports[1+i/4];
        int offset=5+15*(i%4);
        p[offset]=(byte)id;p[offset+1]=0x81;p[offset+3]=0xa5;p[offset+5]=10;
        for(int j=0;j<3;j++)p[offset+6+j]=p[offset+9+j]=(byte)(rgb>>(16-8*j));
        p[offset+12]=2;
        i++;
      }
      return reports;
    }
    public KeyBatch(string path,IDictionary colors){
      if(path.IndexOf("vid_04f2&pid_1830",StringComparison.OrdinalIgnoreCase)<0)throw new ArgumentException("AW510K");
      byte[][] reports=Pack(colors);
      task=Task.Run<bool>(()=>Send(path,reports));
    }
    bool Send(string path,byte[][] reports){
      try{
        using(var h=CreateFile(path,0xc0000000,3,IntPtr.Zero,3,0,IntPtr.Zero)){
          if(h.IsInvalid||cancelled)return false;
          Thread.Sleep(4);
          if(cancelled||!HidD_SetFeature(h,reports[0],65))return false;
          Thread.Sleep(6);
          for(int i=1;i<reports.Length;i++){
            int sent;
            if(cancelled||!WriteFile(h,reports[i],65,out sent,IntPtr.Zero)||sent!=65)return false;
          }
          return true;
        }
      }catch{return false;}
    }
  }
}
