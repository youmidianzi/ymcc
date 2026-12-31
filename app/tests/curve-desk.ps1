# Local test fixtures only. Does not instantiate the hardware sampler or authorize control.
param([string]$Preview)
$ErrorActionPreference='Stop'
$mobile=Join-Path $PSScriptRoot '..\mobile'
. (Join-Path $mobile 'DesktopCooling.ps1')
$thermalHub=@{isA51=$true;identity='test';ownerId=101;watch=[Diagnostics.Stopwatch]::StartNew()}
function Start-Process {throw 'unexpected launch'}
try{
    $thermalHub.panel=New-YmccFanModule $thermalHub
    & $thermalHub.panel {
        param($dir)
        function Check($v,$text){if(!$v){throw $text};"PASS $text"}
        $CheckOnly=$true
        $sample=@{instance='test';pid=101;gpu=@{power=32.3};thermal=@{
            cpu=78;gpu=58;state='ok';mode=161;at=[datetime]::UtcNow.Ticks;
            roles=@('cpu','cpu','gpu','gpu');fans=@(2219,1991,2151,2002)}}
        $power.cpu=46.3
        Update-DesktopMonitor $sample
        Check ($power.gpu -eq 32.3 -and $deck.AccessibleDescription -match '46.3 W') 'power on monitor'
        Check ([double]::IsNaN([Ymcc.Cooling.PackageMeter]::FromEnergy(-1,2)) -and
            [double]::IsNaN([Ymcc.Cooling.PackageMeter]::FromEnergy(1000,10)) -and
            [math]::Abs([Ymcc.Cooling.PackageMeter]::FromEnergy(25000000000,2)-45) -lt .001) 'energy units and discontinuities'
        $sample.gpu.power=$null;Set-DesktopGpuWatts $sample
        Check ([double]::IsNaN($power.gpu)) 'no invented GPU wattage'
        $power.gpu=32.3
        for($i=0;$i -le 40;$i++){
            $curveDesk.Energy(1500*$i,(42+8*[math]::Sin($i*.34)+3*[math]::Sin($i*1.48)),(31+5*[math]::Cos($i*.51)+1.8*[math]::Sin($i*1.1)))
        }
        if($dir){Export-FanPreview (Join-Path $dir 'AA16250-power.png')}
        Show-CurveDesk
        Check ($curveUI.signal -eq 'auth' -and !$gate.thermal) 'preview without controller'
        if($dir){Export-FanPreview (Join-Path $dir 'AA16250-curve.png')}
        $unmapped=$sample.Clone();$unmapped.thermal=$sample.thermal.Clone();$unmapped.thermal.Remove('roles')
        Update-DesktopMonitor $unmapped
        Check (!$curveDesk.RpmMapped -and $deck.AccessibleDescription -match '46.3 W') 'unmapped reader retains watts without assigning roles'
        Update-DesktopMonitor $sample
        Check ($curveDesk.RpmMapped) 'controller confirms grouping'
        $flags=[Reflection.BindingFlags]'NonPublic,Instance'
        function Click-Draft($btn){
            $btn.GetType().GetMethod('OnClick',$flags).Invoke($btn,@([EventArgs]::Empty))
        }
        Click-Draft $cvOffice
        Check (($curveDesk.Points -join ',') -ceq ((@(35,35,40,55,80)*4) -join ',')) 'office preset'
        Click-Draft $cvGame
        Check ((Test-YmccCurve $curveDesk.Points) -and $curveDesk.Points[1] -eq 51 -and $curveDesk.Points[11] -eq 50) 'gaming preset'
        Click-Draft $cvDefault
        Check ($curveDesk.Points[2] -eq 50 -and !$gate.thermal) 'balanced preset does not authorize control'
        function Mouse($method,$x,$y){
            $evt=[Windows.Forms.MouseEventArgs]::new('Left',1,$x,$y,0)
            $curveDesk.GetType().GetMethod($method,$flags).Invoke($curveDesk,@($evt))
        }
        Mouse OnMouseDown 374 271
        Mouse OnMouseMove 374 249
        Mouse OnMouseUp 374 249
        $pts=$curveDesk.Points
        Check ($pts[2] -eq 61 -and $pts[7] -eq 61 -and $pts[12] -eq 50 -and !$gate.thermal) 'drag paired CPU only'
        $curveDesk.Together=$false
        Mouse OnMouseDown 591 387
        Mouse OnMouseDown 361 531
        Mouse OnMouseMove 361 499
        Mouse OnMouseUp 361 499
        $pts=$curveDesk.Points
        Check ($pts[12] -eq 50 -and $pts[17] -eq 66) 'independent GPU drag'
        $file=Join-Path ([IO.Path]::GetTempPath()) ('YMCC-curve-'+[Guid]::NewGuid().ToString('N')+'.json')
        try{
            Save-CurveFile $file $pts
            Save-CurveFile $file $pts
            Check (((Read-CurveFile $file) -join ',') -eq ($pts -join ',')) 'atomic update and reload'
            [IO.File]::WriteAllText($file,'{"version":1,"points":[0]}')
            $refused=$false
            try{Read-CurveFile $file}catch{$refused=$true}
            Check $refused 'malformed preset rejected'
        }finally{if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
        $s=@{state='ready';layout='test4';mode=161;balanced=160;canProfile=$true;modes=@(160,161)
            canBoost=$true;manual=$false;rev=1;roles=@('cpu','cpu','gpu','gpu');rpm=@(2219,1991,2151,2002)
            maxRpm=@(5500,5200,5570,5600);boost=@(0,0,0,0);cpu=78;gpu=58;canBalance=$true;rpmCheck=@{ready=$false}}
        $gate.thermal=@{shared=$true;panel=$true}
        try{
            Update-FanPanel $s
            Check ($curveUI.signal -eq 'balance') 'separate balance step'
            $s=$s.Clone();$s.rev++;$s.mode=160;$s.rpmCheck=@{ready=$true}
            Update-FanPanel $s
            Check ($curveUI.signal -eq 'start') 'separate confirmation'
            $s=$s.Clone();$s.rev++;$s.mode=0;$s.manual=$true;$s.canBoost=$false
            $s.rpmCheck=@{curve=$true;active=$true;targets=@(48,48,46,46);changes=1}
            Update-FanPanel $s
            Check ($curveUI.signal -eq 'stop' -and !$cvSave.Enabled) 'stop accessible while live'
            $s.rpmCheck.targets=@(58,58,46,46)
            Update-FanPanel $s
            Check ($rows[0].value.Text -eq '58%') 'dynamic targets refreshed on same revision'
            Update-FanPanel @{state='off'}
            Update-CurveDesk
            Check (!$curveUI.signal -and !$cvAction.Enabled) 'disconnect disables curve action'
        }finally{$gate.thermal=$null}
    } $Preview
}finally{Close-YmccFanHost}
