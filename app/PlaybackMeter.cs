// Render peak or shared loopback by default. A pinned input requires an explicit, short-lived UI session.
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace Ymcc {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumerator {}
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevices {
        void EnumAudioEndpoints(int flow, uint mask, out IntPtr devices);
        void GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
        void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id,out IDevice device);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice {
        void Activate(ref Guid iid, uint context, IntPtr activation, [MarshalAs(UnmanagedType.IUnknown)] out object obj);
        void OpenPropertyStore(uint mode, out IntPtr props);
        void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        void GetState(out uint state);
    }
    // IAudioEndpointVolume. Only the two query slots are called.
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IInputVolume {
        void Skip0(); void Skip1(); void Skip2(); void Skip3(); void Skip4(); void Skip5();
        void GetMasterVolumeLevelScalar(out float scalar);
        void Skip7(); void Skip8(); void Skip9(); void Skip10(); void Skip11();
        void GetMute(out int muted);
    }
    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPeak { void GetPeakValue(out float level); }

    [ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioClient {
        void Initialize(int mode,uint flags,long duration,long periodicity,IntPtr format,IntPtr session);
        void GetBufferSize(out uint size);
        void GetStreamLatency(out long latency);
        void GetCurrentPadding(out uint padding);
        void IsFormatSupported(int mode,IntPtr format,out IntPtr closest);
        void GetMixFormat(out IntPtr format);
        void GetDevicePeriod(out long def,out long min);
        void Start();
        void Stop();
        void Reset();
        void SetEventHandle(IntPtr handle);
        void GetService(ref Guid iid,[MarshalAs(UnmanagedType.IUnknown)] out object service);
    }
    [ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ICapture {
        void GetBuffer(out IntPtr data,out uint frames,out uint flags,IntPtr position,IntPtr time);
        void ReleaseBuffer(uint frames);
        void GetNextPacketSize(out uint frames);
    }

    // Hann window and radix-2 FFT. Only levels leave the analyser, never samples.
    public sealed class Bands {
        const int N=2048;
        readonly double[] re=new double[N],im=new double[N],win=new double[N],cos=new double[N],sin=new double[N];
        // First six entries are the legacy logarithmic meter. The next 16
        // retain linear amplitudes from the same FFT for the vertical bars.
        public const int WaveSize=6+16;
        readonly int[] peaks=new int[WaveSize],recent=new int[WaveSize];
        readonly double[] columnEnergy=new double[16];
        readonly byte[] columnOfBin=new byte[N/2];
        bool ready;
        long delivered=-1;
        readonly double[] edges={35,130,330,850,2200,5500,16000};
        readonly double[] gain={1,1.15,1.45,1.8,2.2,3};
        readonly int rate;
        int index;
        public Bands(int hz){
            rate=hz;
            double[] upper={94,155,235,340,480,665,915,1250,1700,2300,3120,4230,5720,7750,11000,16000};
            double binHz=(double)hz/N;
            // Keep at least one bin in each low band at high sample rates.
            double lower=35;
            for(int i=0;i<upper.Length;i++){
                upper[i]=Math.Max(upper[i],lower+binHz);
                lower=upper[i];
            }
            for(int i=0,col=0;i<N/2;i++){
                while(col<15 && i*binHz>=upper[col])col++;
                columnOfBin[i]=(byte)col;
            }
            for(int i=0;i<N;i++){
                double a=2*Math.PI*i/N;
                cos[i]=Math.Cos(a);sin[i]=-Math.Sin(a);win[i]=.5-.5*cos[i];
            }
        }
        public int[] Take(){
            lock(peaks){
                int[] v=new int[6];Array.Copy(peaks,v,6);
                Array.Clear(peaks,0,WaveSize);ready=false;return v;
            }
        }
        // The light clock can run faster than an FFT window. A missing
        // window isn't silence; hold the last one briefly, never indefinitely.
        public int[] TakeLatest(long now){return TakeLatest(now,false);}
        public int[] TakeLatest(long now,bool waveform){
            lock(peaks){
                if(ready){
                    Array.Copy(peaks,recent,WaveSize);Array.Clear(peaks,0,WaveSize);
                    ready=false;delivered=now;
                }
                int[] result=new int[waveform?WaveSize:6];
                if(delivered>=0 && now-delivered<=Math.Max(90,2048000/rate+45)){
                    Array.Copy(recent,result,result.Length);
                }
                return result;
            }
        }
        public void Push(double sample){
            re[index]=sample*win[index];im[index]=0;
            if(++index!=N)return;
            index=0;
            for(int i=1,j=0;i<N;i++){
                int bit=N>>1;
                while((j&bit)!=0){j^=bit;bit>>=1;}
                j^=bit;
                if(i<j){double v=re[i];re[i]=re[j];re[j]=v;}
            }
            for(int half=1;half<N;half*=2){
                int step=N/(2*half);
                for(int p=0;p<N;p+=2*half)for(int k=0;k<half;k++){
                    int a=p+k,b=a+half,t=k*step;
                    double x=cos[t]*re[b]-sin[t]*im[b], y=sin[t]*re[b]+cos[t]*im[b];
                    re[b]=re[a]-x;im[b]=im[a]-y;re[a]+=x;im[a]+=y;
                }
            }
            lock(peaks){
                ready=true;
                Array.Clear(columnEnergy,0,columnEnergy.Length);
                int bin=0;
                for(int band=0;band<6;band++){
                    double energy=0;
                    while(bin<N/2 && (double)bin*rate/N<edges[band+1]){
                        if((double)bin*rate/N>=edges[0]){
                            double power=re[bin]*re[bin]+im[bin]*im[bin];
                            energy+=power;
                            columnEnergy[columnOfBin[bin]]+=power;
                        }
                        bin++;
                    }
                    double rms=Math.Sqrt(energy)*2.31/N*gain[band];
                    int v=rms<.0006?0:(int)Math.Min(1000,1000*Math.Log10(1+45*rms));
                    peaks[band]=Math.Max(peaks[band],v);
                }
                for(int i=0;i<columnEnergy.Length;i++){
                    double rms=Math.Sqrt(columnEnergy[i])*2.31/N;
                    int value=rms<.0006?0:(int)Math.Round(10000*Math.Min(1,rms));
                    peaks[6+i]=Math.Max(peaks[6+i],value);
                }
            }
        }
    }
    // Keep the render stream alive when the user attaches or detaches the array.
    // Independent clocks and sample rates meet only after analysis. The louder
    // value wins per frequency, so speaker bleed won't be added a second time.
    public sealed class PlaybackMeter {
        readonly bool spectrum;
        readonly EndpointMeter output;
        EndpointMeter mic;
        public PlaybackMeter():this(false){}
        public PlaybackMeter(bool useSpectrum){
            spectrum=useSpectrum;
            output=new EndpointMeter(useSpectrum,null);
        }
        public int Age { get {return output.Age;} }
        public int Level { get {return output.Level;} }
        public string Error { get {return output.Error;} }
        public string InputError {
            get {return mic==null?null:mic.Error??(mic.Age>1800?"内置麦克风未及时响应":null);}
        }
        public int SystemLevel {get;private set;}
        public int InputLevel {get;private set;}
        public static void CheckInput(string id){EndpointMeter.CheckInput(id);}
        public void EnableInput(string id){
            if(mic!=null || String.IsNullOrEmpty(id))throw new InvalidOperationException("请先关闭当前麦克风联动");
            mic=new EndpointMeter(spectrum,id);
        }
        public bool RenewInput(){return mic!=null && mic.RenewInput();}
        public void DisableInput(){
            if(mic!=null){mic.Stop();mic=null;}
            InputLevel=0;
        }
        public void Stop(){DisableInput();output.Stop();}
        public int TakePeak(){
            int system=output.TakePeak(),voice=mic==null?0:mic.TakePeak();
            SystemLevel=system/10;InputLevel=voice/10;
            return Math.Max(system,voice);
        }
        static int MeterLevel(int[] frame){
            int peak=0;
            for(int i=0;i<6;i++)peak=Math.Max(peak,frame[i]);
            return peak/10;
        }
        public static int[] Combine(int[] system,int[] voice){
            if(system.Length!=voice.Length)throw new ArgumentException("频谱长度不同");
            for(int i=0;i<system.Length;i++)system[i]=Math.Max(system[i],voice[i]);
            return system;
        }
        int[] ReadSpectrum(bool wave){
            int[] system=wave?output.TakeWave():output.TakeBands();
            if(mic==null)return system;
            int[] voice=wave?mic.TakeWave():mic.TakeBands();
            SystemLevel=MeterLevel(system);InputLevel=MeterLevel(voice);
            return Combine(system,voice);
        }
        public int[] TakeWave(){return ReadSpectrum(true);}
        public int[] TakeBands(){return ReadSpectrum(false);}
    }

    sealed class EndpointMeter {
        readonly bool spectrum;
        readonly string input;
        long renewed;
        const int LeaseMs=15000;
        public bool RenewInput(){
            long now=clock.ElapsedMilliseconds;
            if(input==null || stop || error!=null || now-Interlocked.Read(ref renewed)>=LeaseMs)return false;
            Interlocked.Exchange(ref renewed,now);
            return true;
        }
        static void CheckLevel(IDevice device){
            object raw=null;
            try{
                uint state; device.GetState(out state);
                if(state!=1)throw new InvalidOperationException("内置麦克风不可用");
                Guid iid=typeof(IInputVolume).GUID;
                device.Activate(ref iid,1,IntPtr.Zero,out raw);
                var volume=(IInputVolume)raw;
                int muted;float level;
                volume.GetMute(out muted);
                volume.GetMasterVolumeLevelScalar(out level);
                if(muted!=0 || level<=0)throw new InvalidOperationException("内置麦克风已静音或音量为零，请先在 Windows 声音设置中检查输入");
            }finally{Release(raw);}
        }
        // Preflight the capture endpoint before releasing an existing music effect. No stream is opened here.
        public static void CheckInput(string id){
            if(String.IsNullOrEmpty(id)||!id.StartsWith("{0.0.1.00000000}.",StringComparison.Ordinal))
                throw new InvalidOperationException("无法确认内置麦克风");
            IDevices devices=null;IDevice device=null;
            try{
                devices=(IDevices)new MMDeviceEnumerator();
                devices.GetDevice(id,out device);
                CheckLevel(device);
            }finally{Release(device);Release(devices);}
        }
        volatile Bands analyser;
        public int[] TakeBands(){var b=analyser;return b==null?new int[6]:b.TakeLatest(clock.ElapsedMilliseconds);}
        public int[] TakeWave(){var b=analyser;return b==null?new int[Bands.WaveSize]:b.TakeLatest(clock.ElapsedMilliseconds,true);}
        static void CheckDevice(IDevices devices,string id){
            IDevice next=null;
            try {
                devices.GetDefaultAudioEndpoint(0,1,out next);
                string current;next.GetId(out current);
                if(current!=id)throw new InvalidOperationException("播放设备已切换，请重新启动音乐律动");
            } finally {Release(next);}
        }
        void ReadSharedAudio(IDevices devices,IDevice device,string id){
            object client=null,reader=null;
            IntPtr fmt=IntPtr.Zero;
            try {
                Guid iid=typeof(IAudioClient).GUID;
                device.Activate(ref iid,1,IntPtr.Zero,out client);
                var audio=(IAudioClient)client;
                audio.GetMixFormat(out fmt);
                int tag=(ushort)Marshal.ReadInt16(fmt),ch=Marshal.ReadInt16(fmt,2),hz=Marshal.ReadInt32(fmt,4);
                int stride=Marshal.ReadInt16(fmt,12),bits=Marshal.ReadInt16(fmt,14);
                if(tag==65534 && Marshal.ReadInt16(fmt,16)>=22)tag=Marshal.ReadInt32(fmt,24);
                if(ch<1||ch>32||hz<16000||hz>192000||stride!=ch*(bits/8)||
                    !(tag==3&&bits==32 || tag==1&&bits==16))
                    throw new InvalidOperationException(input==null?"播放格式不支持频谱，请使用音量律动":"内置麦克风格式不支持");
                // Shared mode in both cases. Only eRender needs AUDCLNT_STREAMFLAGS_LOOPBACK.
                audio.Initialize(0,input==null?0x20000u:0u,1000000,0,fmt,IntPtr.Zero);
                iid=typeof(ICapture).GUID;
                audio.GetService(ref iid,out reader);
                var capture=(ICapture)reader;
                uint max;audio.GetBufferSize(out max);
                var samples=new byte[checked((int)max*stride)];
                var bands=spectrum?new Bands(hz):null;analyser=bands;
                int ticks=0;
                if(stop)return;
                audio.Start();
                try {
                    while(!stop){
                        if(input!=null && clock.ElapsedMilliseconds-Interlocked.Read(ref renewed)>=LeaseMs)
                            throw new InvalidOperationException("控制页面未连接，已关闭麦克风");
                        if(++ticks==50){
                            ticks=0;
                            if(input==null)CheckDevice(devices,id);else CheckLevel(device);
                        }
                        double loudest=0;
                        for(int packet=0;!stop && packet<16;packet++){
                            uint n,flags;IntPtr data;
                            capture.GetNextPacketSize(out n);
                            if(n==0)break;
                            capture.GetBuffer(out data,out n,out flags,IntPtr.Zero,IntPtr.Zero);
                            if(n==0)break;
                            try {
                                if(n>max)throw new InvalidOperationException("播放数据超出缓冲区");
                                if((flags&2)==0)Marshal.Copy(data,samples,0,(int)n*stride);
                            } finally {capture.ReleaseBuffer(n);}
                            for(int p=0;p<n*stride;p+=stride){
                                double v=0;
                                if((flags&2)==0)for(int c=0;c<ch;c++)
                                    v+=tag==3?BitConverter.ToSingle(samples,p+c*4):BitConverter.ToInt16(samples,p+c*2)/32768.0;
                                if(spectrum)bands.Push(v/ch);
                                else loudest=Math.Max(loudest,Math.Abs(v/ch));
                            }
                        }
                        if(!spectrum){
                            level=(int)(1000*Math.Min(1,loudest));
                            lock(this){peak=Math.Max(peak,level);}
                        }
                        last=(int)clock.ElapsedMilliseconds;
                        Thread.Sleep(20);
                    }
                } finally {audio.Stop();}
            } finally {
                if(fmt!=IntPtr.Zero)Marshal.FreeCoTaskMem(fmt);
                Release(reader);Release(client);
            }
        }

        static readonly int[] running=new int[2];
        readonly int slot;
        readonly Stopwatch clock=Stopwatch.StartNew();
        volatile bool stop;
        volatile int last, level, peak;
        volatile string error;
        public string Error { get { return error; } }
        public int Age { get { return unchecked((int)clock.ElapsedMilliseconds-last); } }
        public int Level { get { return level; } }
        public int TakePeak() { lock(this){int p=peak; peak=0;return p;} }
        Thread worker;
        public void Stop(){stop=true;if(worker!=null)worker.Join(150);}
        public EndpointMeter(bool useSpectrum,string internalMicId){
            if(internalMicId!=null)CheckInput(internalMicId);
            input=internalMicId;
            spectrum=useSpectrum;
            slot=input==null?0:1;
            if(Interlocked.CompareExchange(ref running[slot],1,0)!=0) throw new InvalidOperationException("音量表正在退出，请稍后再试");
            try {
                var t=worker=new Thread(Run);
                t.IsBackground=true;
                t.Priority=ThreadPriority.BelowNormal;
                t.SetApartmentState(ApartmentState.MTA);
                t.Start();
            } catch { Interlocked.Exchange(ref running[slot],0);throw; }
        }
        static void Release(object obj) {
            if(obj!=null)try{Marshal.ReleaseComObject(obj);}catch(COMException){}
        }
        void Run(){
            IDevices devices=null;IDevice device=null;object raw=null;
            try {
                devices=(IDevices)new MMDeviceEnumerator();
                if(input!=null)devices.GetDevice(input,out device);
                else devices.GetDefaultAudioEndpoint(0,1,out device); // eRender, eMultimedia
                string id;device.GetId(out id);
                if(input!=null && !String.Equals(id,input,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("内置麦克风已改变");
                if(spectrum||input!=null){ReadSharedAudio(devices,device,id);return;}
                Guid iid=typeof(IPeak).GUID;
                device.Activate(ref iid,1,IntPtr.Zero,out raw);
                IPeak meter=(IPeak)raw;
                int ticks=0;
                while(!stop){
                    if(++ticks==25){
                        ticks=0;
                        IDevice next=null;
                        try {
                            devices.GetDefaultAudioEndpoint(0,1,out next);
                            string current;next.GetId(out current);
                            if(current!=id){error="播放设备已切换，请重新启动音乐律动";break;}
                        }finally{Release(next);}
                    }
                    float v;meter.GetPeakValue(out v);
                    if(!(v>=0 && v<=1))throw new InvalidOperationException();
                    level=(int)(1000*v);
                    lock(this){peak=Math.Max(peak,level);}
                    last=(int)clock.ElapsedMilliseconds;
                    Thread.Sleep(40);
                }
            } catch(InvalidOperationException e){error=e.Message;}
            catch(Exception e){
                error=(input==null?"播放音量表不可用":"内置麦克风不可用，请检查隐私权限或设备占用")+" ("+e.HResult.ToString("X8")+")";
            }
            finally{Release(raw);Release(device);Release(devices);Interlocked.Exchange(ref running[slot],0);}
        }
    }
}

