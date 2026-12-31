# Stand-alone inventory. Does not start a session, server or thermal worker.
param([switch]$Elevated,[switch]$Library)
function Format-CoolingReport($model,$s) {
    $map=@{0='自定义';150='安静';151='平衡';152='平衡性能';153='高性能';160='平衡';161='平衡性能';162='凉爽';163='安静';164='性能';165='低功耗';171='G 模式'}
    $preset=if($null -ne $s.mode -and $map.ContainsKey([int]$s.mode)){$map[[int]$s.mode]}else{'未知'}
    $list=@($s.modes|ForEach-Object {$map[[int]$_]})
    $g=if($s.game){'当前开启'}elseif($s.canGame){'可尝试开启'}else{'当前未开放'}
    $fans=if($s.canBoost){'可尝试调节增强量'}else{'当前未开放增强'}
    $rpm=@($s.rpm|ForEach-Object {if($null -eq $_){'—'}else{[string]$_}})
    $tcc=if($null -ne $s.offset){"当前 $($s.max-$s.offset)°C，可调范围 $($s.max-$s.range)–$($s.max)°C"}else{'未读到有效范围或当前值'}
    if(!$s.canOffset -and $null -ne $s.offset){$tcc="当前 $($s.max-$s.offset)°C，仅读取"}
    if($s.trial){
        if(!$s.game){$g='需从电脑风扇控制面板单独验证'}
        $fans='需从电脑风扇控制面板单独验证'
        $tcc=if($null -ne $s.offset){"当前 $($s.max-$s.offset)°C，仅读取"}else{'待测'}
    }
    $labels=@{cpu='CPU';gpu='GPU';shared='共用';unknown='未标注'}
    $detail=for($i=0;$i -lt $s.rpm.Count;$i++){
        $cap=if($s.maxRpm[$i]){$s.maxRpm[$i]}else{'—'}
        $role=if($s.layout -ceq 'ALIENWARE15DA15260/50.51/cpu.gpu'){'共享散热'}else{$labels[$s.roles[$i]]}
        '风扇 {0:D2}　{1}　{2} / {3} RPM' -f ($i+1),$role,$rpm[$i],$cap
    }
    $lines=@(
        "$model"
        ''
        "当前档位　$preset"
        ('固件档位　'+$(if($list.Count){$list -join ' / '}else{'未识别'}))
        "G 散热档　$g"
        "风扇通道　$($s.rpm.Count) 路，$fans"
        '通道关联　当前转速 / 固件最高转速'
        ($detail -join [Environment]::NewLine)
        "CPU 温控点　 $tcc"
        ''
        '结果来自只读查询，未验证写入。未调整温度墙、风扇或性能。'
        '按 Ctrl+C 可复制本窗口内容。'
    )
    return $lines -join [Environment]::NewLine
}
if($Library){return}
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
$title='YMCC · 散热兼容性检查'
try{
    $user=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if(!$user.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
        if($Elevated){throw 'Administrator required'}
        $question='只读查询本机固件公开的 G 模式、性能档、风扇和 CPU 温控点信息。需要 Windows 管理员授权，不会修改设置或连接手机。继续吗？'
        if([Windows.Forms.MessageBox]::Show($question,$title,'YesNo','Question') -eq 'Yes'){
            Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -WindowStyle Hidden -ArgumentList @('-NoProfile','-NonInteractive','-File',('"'+$PSCommandPath+'"'),'-Elevated')
        }
        return
    }
    . (Join-Path $PSScriptRoot 'Board.ps1')
    $pc=Get-CimInstance Win32_ComputerSystem -Property Manufacturer,Model,PCSystemType -OperationTimeoutSec 3 -ErrorAction Stop
    if(!(Resolve-YmccPlatform $pc).probe){
        [void][Windows.Forms.MessageBox]::Show('本机型号或机箱信息未满足散热探测条件。未读取固件，未改动设置。',$title,'OK','Information')
        return
    }
    $units=@(Get-CimInstance -Namespace root\wmi -ClassName AWCCWmiMethodFunction -OperationTimeoutSec 3 -ErrorAction Stop)
    if($units.Count -ne 1){throw 'ambiguous'}
    $adapter=New-YmccBoard $pc $units[0]
    Initialize-YmccA15 $adapter $pc
    $state=Get-YmccBoardState $adapter
    $text=Format-CoolingReport $pc.Model $state
    [void][Windows.Forms.MessageBox]::Show($text,$title,'OK','Information')
}catch{
    [void][Windows.Forms.MessageBox]::Show('无法完成只读检查。请确认已授权，且本机固件提供可识别的 Dell 散热接口。未改动设置。',$title,'OK','Warning')
}
