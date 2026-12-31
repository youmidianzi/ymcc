# Local UI guidance only. The worker remains the sole authority for eligibility
# and grants. No file is ever read back to enable a control.
function New-A15Guide($pc){
    $platform=Resolve-YmccPlatform $pc
    $exact=($platform.code -eq 'DA15260' -and $platform.thermalPolicy -eq 'a15-trial' -and
        $pc.PCSystemType -eq 2 -and (([string]$pc.Model -replace '[^A-Za-z0-9]','') -eq 'ALIENWARE15DA15260'))
    return @{eligible=$exact;label=$platform.label;next='';expires=0L;after=0L;rev=0
        report='';recorded=$false;prompting=$false}
}

function Get-A15GuideHint($c){
    if($c.trial.fault){return '未确认恢复，调节已锁定。请立即在 AWCC 核对风扇并切回平衡。'}
    if(!$c.trial){return '仅监测。主板、BIOS 或散热接口与已核对的样机不一致，未开启调节。'}
    if($c.manual -or $c.game){return ''}
    if($c.mode -ne 160){return '请在 AWCC 切回平衡档。这里会自动更新，无需重开。'}
    if($c.fanGuard -eq 'battery'){return '请接通电源。供电正常后，这里会自动更新。'}
    if($c.fanGuard -in 'feedback','sensors' -or $null -eq $c.cpu -or $null -eq $c.gpu){
        return '温度或转速读数不完整，请等待传感器恢复。'
    }
    if($c.cpu -ge 70 -or $c.gpu -ge 65){return '先关闭游戏，等 CPU 低于 70°C、GPU 低于 65°C。温度会自动刷新。'}
    if(($c.boost -join ',') -ne '0,0'){return '请先在原厂软件恢复自动风扇，等待两路增强量归零。'}
    if(!$c.trial.ready){return '请退出其他散热调节，等待电脑进入空闲平衡状态。'}
    if($c.trial.game){return 'G 模式已验证并恢复平衡。下一步确认双风扇增强，完成后即可分别调节。'}
    return '条件已满足。先验证 G 模式，再验证双风扇。每项都需确认，验证后尝试恢复平衡。'
}

function Set-A15GuideReceipt($guide,$command,$c,[long]$now){
    $guide.next=''
    # Only a confirmed G round trip can suggest the second test. Require a
    # distinct subsequent sample from the same revision, even on fast machines.
    if($command.action.kind -eq 'checkG' -and $command.sequence -gt 0 -and
       $command.receipt.ack -eq $command.sequence -and $command.receipt.result -eq 'ok' -and
       $c.trial.game -and $c.trial.ready -and !$c.trial.fault -and !$c.trial.fans -and
       $c.mode -eq 160 -and ($c.boost -join ',') -eq '0,0' -and $c.stamp -gt 0){
        $guide.next='checkFans';$guide.after=$c.stamp;$guide.rev=$c.rev;$guide.expires=$now+12000
    }
}

function Pop-A15GuidePrompt($guide,$c,[long]$now,[bool]$focused,[bool]$busy){
    if(!$guide.next -or $guide.prompting){return}
    $step=$guide.next
    if(!$guide.eligible -or $busy -or $now -ge $guide.expires){$guide.next='';return}
    if($c.state -eq 'loading' -and $step -eq 'checkG'){return}
    if($c.state -ne 'ready' -or $c.layout -cne 'ALIENWARE15DA15260/50.51/cpu.gpu' -or
       !$c.trial.ready -or $c.trial.fault -or $c.trial.fans -or $c.manual -or $c.game -or
       $c.mode -ne 160 -or ($c.boost -join ',') -ne '0,0' -or
       ($step -eq 'checkG' -and $c.trial.game) -or
       ($step -eq 'checkFans' -and (!$c.trial.game -or $c.rev -ne $guide.rev))){
        $guide.next='';return
    }
    if(!$focused -or $c.stamp -le $guide.after){return}
    # Consume before showing a modal dialog. Its nested message loop runs the timer too.
    $guide.next=''
    if($step -in 'checkG','checkFans'){return $step}
}

function Write-A15GuideRecord($guide,$c,[string]$event){
    if(!$guide.report){return}
    try{
        $line=('{0:HH:mm:ss}  {1}' -f [datetime]::Now,$event)
        if($c.state -eq 'ready'){
            $line+="  档位=$($c.mode) 温度(C)=$($c.cpu)/$($c.gpu) 转速(RPM)=$($c.rpm -join '/') 增强量=$($c.boost -join '/')"
            $line+="  本次验证 G=$([bool]$c.trial.game) 双风扇=$([bool]$c.trial.fans) 恢复异常=$([bool]$c.trial.fault)"
        }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($guide.report))
        [IO.File]::AppendAllText($guide.report,$line+[Environment]::NewLine,[Text.Encoding]::UTF8)
    }catch{$guide.report=''}
}
