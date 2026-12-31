# Packaged by Build-A15Quick. Keep the archive locked until extraction ends.
param([switch]$CheckOnly)
$ErrorActionPreference='Stop'
$expected='__ARCHIVE_DIGEST__'
$stage='文件校验'
try{
    if(!$CheckOnly){Write-Host 'YMCC   正在核对文件和机型，请稍候…'}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=Join-Path $PSScriptRoot 'A15.zip'
    $handle=[IO.File]::Open($archive,'Open','Read','Read')
    try{
        if((Get-FileHash -InputStream $handle -Algorithm SHA256).Hash -cne $expected){throw 'archive checksum mismatch'}
        $stage='加载本机副本'
        $target=Join-Path ([IO.Path]::GetTempPath()) ('YMCC-A15-'+[guid]::NewGuid().ToString('N'))
        if(Test-Path -LiteralPath $target){throw 'working folder collision'}
        $contents=[IO.Compression.ZipFile]::OpenRead($archive)
        try{$files=@($contents.Entries | ForEach-Object {$_.FullName.Replace('/','\')})}
        finally{$contents.Dispose()}
        [IO.Compression.ZipFile]::ExtractToDirectory($archive,$target)
    }finally{$handle.Dispose()}
    $stage='识别电脑和启动面板'
    try{
        & (Join-Path $target 'app\mobile\FanPanel.ps1') -QuickSetup -CheckOnly:$CheckOnly
    }finally{
        # Only remove files from this extracted, checked archive, never reports
        # or the user's original folder. Do not traverse extra subdirectories.
        $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
        if((Split-Path $target) -eq $tempRoot -and (Split-Path $target -Leaf) -match '^YMCC-A15-[a-f0-9]{32}$'){
            try{
                $folders=@($target,(Join-Path $target 'app'),(Join-Path $target 'app\mobile'))
                foreach($folder in $folders){
                    if([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint){throw 'changed folder'}
                }
                foreach($file in $files){
                    $path=[IO.Path]::GetFullPath((Join-Path $target $file))
                    if((Split-Path $path) -in $folders){[IO.File]::Delete($path)}
                }
                foreach($index in 2,1,0){[IO.Directory]::Delete($folders[$index],$false)}
            }catch{}
        }
    }
}catch{
    if($CheckOnly){throw}
    Add-Type -AssemblyName System.Windows.Forms
    $tip=if($stage -eq '文件校验'){'请检查 U 盘及 YMCC-Quick 文件夹是否完整。'}else{'请检查本机权限和 Windows 管理服务。'}
    [void][Windows.Forms.MessageBox]::Show("$stage 未完成。$tip",'YMCC · 快速适配','OK','Warning')
    exit 1
}
