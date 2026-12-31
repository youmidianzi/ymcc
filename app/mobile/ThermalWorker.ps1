# Elevated, session-bound firmware worker. No network, no arbitrary input.
param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Channel,
      [Parameter(Mandatory=$true)][ValidateRange(1,2147483647)][int]$Owner)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Board.ps1')
function Publish-BoardReply($view,$info,$number,$result){
    $reply=@{info=$info;ack=$number;result=$result}
    # Local receipt only, kept outside 'info' so it is not forwarded to phones.
    if($board.fanChecks){$reply.checks=$board.fanChecks}
    $json=$reply|ConvertTo-Json -Compress -Depth 5
    $bytes=[Text.Encoding]::UTF8.GetBytes($json)
    if($bytes.Length -gt 3936){throw 'response length'}
    $view.Write(48,[long]0)
    $view.WriteArray(64,$bytes,0,$bytes.Length)
    $view.Write(56,[int]$bytes.Length)
    $view.Write(48,[long][datetime]::UtcNow.Ticks)
}
$parent=[Diagnostics.Process]::GetProcessById($Owner)
$map=[IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting("Local\YMCC-Cooling-$Channel")
$view=$map.CreateViewAccessor(0,4096)
# Only one instance may own the firmware, including the independent fan panel.
$created=$false
$mutex=[Threading.Mutex]::new($false,'Local\YMCC-Thermal-Controller-v1',[ref]$created)
$board=$null;$last=0;$code='ok';$lastWrite=-10000
$clock=[Diagnostics.Stopwatch]::StartNew()
$next=0L;$pendingRestore=$false
try{
    if(!$created){
        # A refused window must not keep the owner's named object alive.
        $mutex.Dispose()
        while(!$parent.HasExited -and $view.ReadInt64(0) -gt 0){
            Publish-BoardReply $view @{state='busy'} 0 'changed'
            Start-Sleep -Milliseconds 1200
        }
        return
    }
    try{
        $pc=Get-CimInstance Win32_ComputerSystem -Property Manufacturer,Model,PCSystemType -OperationTimeoutSec 3 -ErrorAction Stop
        if(!(Resolve-YmccPlatform $pc).probe){throw 'unsupported'}
        $dev=@(Get-CimInstance -Namespace root\wmi -ClassName AWCCWmiMethodFunction -OperationTimeoutSec 3 -ErrorAction Stop)
        if($dev.Count -ne 1){throw 'ambiguous'}
        $board=New-YmccBoard $pc $dev[0]
        Initialize-YmccA15 $board $pc
        Initialize-YmccRpmCheck $board $pc
    }catch{$board=$null}
    while(!$parent.HasExited){
        $pulse=$view.ReadInt64(0)
        if($pulse -le 0){break}
        $age=[datetime]::UtcNow.Ticks-$pulse
        $now=$clock.ElapsedMilliseconds
        if($age -gt 20*[timespan]::TicksPerSecond -or $age -lt 0 -or ($board.lease.twin -and $age -ge 5*[timespan]::TicksPerSecond)){
            if($board.lease){
                try{
                    if(!$board.lease.rpmCheck){$null=Get-YmccBoardState $board}
                    Restore-YmccAuto $board
                }catch{$pendingRestore=$true;break}
            }
            $next=0;Start-Sleep -Milliseconds 400;continue
        }
        # A desktop poll must not keep a sleeping phone's manual override alive (or vice versa).
        $seconds=if($board.lease.rpmCheck -or $board.lease.twin){5}else{20}
        if($board.lease -and !(Test-YmccSurface $view $board.lease.side $board.lease.joined $seconds)){
            try{
                if(!$board.lease.rpmCheck){$null=Get-YmccBoardState $board}
                if($board.lease.rpmCheck){$code='rpmStopped'}
                if($board.lease.twin){$board.trial.stop='heartbeat'}
                if($board.lease){Restore-YmccAuto $board}
                $next=0
            }catch{$pendingRestore=$true;break}
        }
        $seq=$view.ReadInt32(8)
        if($board -and $seq -gt $last){
            $board.fanChecks=@()
            $kind=$view.ReadInt32(12);$value=$view.ReadInt32(16)
            $slot=$view.ReadInt32(20);$revision=$view.ReadInt32(24)
            $levels=@()
            if($kind -in 6,10,13 -and $value -ge 1 -and $value -le 8){
                $levels=New-Object byte[] $value
                if($view.ReadArray(40,$levels,0,$value) -ne $value){$levels=@()}
            }
            if($kind -eq 11 -and $value -eq 20){
                $levels=New-Object byte[] 20
                if($view.ReadArray(4000,$levels,0,20) -ne 20){$levels=@()}
            }
            if($kind -eq 12 -and $value -eq 10){
                $levels=New-Object byte[] 10
                if($view.ReadArray(4000,$levels,0,10) -ne 10){$levels=@()}
            }
            $side=$view.ReadInt32(28)
            $joined=if($side -in 1,2){$view.ReadInt64((4072+8*$side))}else{0L}
            $delay=[datetime]::UtcNow.Ticks-$view.ReadInt64(32)
            $code='changed'
            if((Test-YmccSurface $view $side $joined) -and $joined -le $view.ReadInt64(32) -and $seq -eq ($last+1) -and $seq -eq $view.ReadInt32(8) -and $now-$lastWrite -ge 950 -and
               $delay -ge 0 -and $delay -lt 5*[timespan]::TicksPerSecond -and $view.ReadInt64(0) -gt 0 -and !$parent.HasExited){
                $lastWrite=$now
                $board.guard=@{owner=$parent;view=$view;seq=$seq;started=$view.ReadInt64(32);side=$side;joined=$joined}
                try{$code=Invoke-YmccAdjustment $board $kind $value $slot $revision $levels}finally{$board.guard=$null}
            }
            $last=$seq;$next=0
        }
        if($now -ge $next){
            $info=if($board){Get-YmccBoardState $board}else{@{state='unsupported'}}
            $rpmWatch=$board.lease.rpmCheck
            $unsafe=if($rpmWatch){!$rpmWatch.armed -or !$info.rpmCheck.active -or $info.rpmCheck.guard}else{!$info.canBoost}
            $stopReason=$info.rpmCheck.guard
            if($board.lease.twin){
                $twin=$board.lease.twin
                $before=$twin.curve.changes
                try{$reason=Step-YmccA15Curve $board $info $parent $view $last}
                catch{$reason='changed'}
                if($reason){$board.trial.stop=$reason}
                if($reason -or $before -ne $twin.curve.changes){
                    $info=Get-YmccBoardState $board
                }else{$info.trial.confirmed=(!$twin.curve.proof.Count)}
                $unsafe=($reason -or !$info.canBoost)
            }
            if($rpmWatch.curve -and !$unsafe){
                try{
                    $changed=$rpmWatch.curve.changes
                    $stopReason=Step-YmccCurve $board $info $parent $view $last
                    if(!$stopReason -and $changed -ne $rpmWatch.curve.changes){
                        $info=Get-YmccBoardState $board
                        $stopReason=$info.rpmCheck.guard
                        if(!$info.rpmCheck.active){$stopReason='changed'}
                    }
                }catch{$stopReason='changed'}
                $unsafe=[bool]$stopReason
            }
            if($board.lease -and $unsafe){
                try{
                    Restore-YmccAuto $board
                    $info=Get-YmccBoardState $board
                    if($rpmWatch){
                        $code='rpmStopped'
                        if($info.rpmCheck){$info.rpmCheck.stopped=$stopReason}
                    }else{$code='unconfirmed'}
                }
                catch{$code='restore';$pendingRestore=$true}
            }
            if($info.state -eq 'ready'){$info.manualSide=[int]$board.lease.side}
            # Consumers may stop the desktop curve but cannot mix manual
            # levels into it. The internal guard still checks canBoost.
            if($board.lease.twin){$info.canBoost=$false}
            Publish-BoardReply $view $info $last $code
            if($pendingRestore){break}
            $next=$clock.ElapsedMilliseconds+$(if($board.lease.rpmCheck -or $board.lease.twin){900}else{2100})
        }
        Start-Sleep -Milliseconds 125
    }
}finally{
    if($board.lease){
        try{
            if(!$board.lease.rpmCheck){$null=Get-YmccBoardState $board}
            Restore-YmccAuto $board
        }catch{
            Add-Type -AssemblyName System.Windows.Forms
            [void][Windows.Forms.MessageBox]::Show('未能确认恢复原厂自动散热，请在电脑检查实际风扇转速和性能档位。','YMCC · 请检查散热')
        }
    }
    $mutex.Dispose();$view.Dispose();$map.Dispose();$parent.Dispose()
}
