# Compile the approved circular avatar as a multi-resolution Windows resource.
# No full-resolution personal photograph is added to the release directory.
param([Parameter(Mandatory=$true)][string]$AvatarPath)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName WindowsBase,PresentationCore,PresentationFramework
$base=Split-Path $PSScriptRoot
$source=[Windows.Media.Imaging.BitmapFrame]::Create([uri]::new((Resolve-Path -LiteralPath $AvatarPath).Path))
$brush=[Windows.Media.ImageBrush]::new($source)
$brush.Stretch='UniformToFill'
$frames=[ordered]@{}
foreach ($size in 16,24,32,48,64,128,256) {
    $vis=New-Object Windows.Media.DrawingVisual
    $ctx=$vis.RenderOpen()
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($vis,'HighQuality')
    $r=$size/2.0
    $ctx.DrawEllipse($brush,$null,[Windows.Point]::new($r,$r),$r,$r)
    $ctx.Close()
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new($size,$size,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($vis)
    $enc=New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $mem=New-Object IO.MemoryStream
    $enc.Save($mem)
    $frames.Add([string]$size,$mem.ToArray())
    $mem.Dispose()
}
$target=Join-Path $base 'YMCC.ico'
$out=[IO.BinaryWriter]::new([IO.File]::Create($target))
try {
    $out.Write([uint16]0)
    $out.Write([uint16]1)
    $out.Write([uint16]$frames.Count)
    $offset=6+16*$frames.Count
    foreach($key in $frames.Keys) {
        $n=[byte]([int]$key % 256)
        $out.Write([byte[]]@($n,$n,0,0))
        $out.Write([uint16]1)
        $out.Write([uint16]32)
        $out.Write([uint32]$frames[$key].Length)
        $out.Write([uint32]$offset)
        $offset+=$frames[$key].Length
    }
    foreach($data in $frames.Values){$out.Write([byte[]]$data)}
} finally { $out.Dispose() }

# Embed the two small frames so paired phones never need to fetch the photo.
$tab='data:image/png;base64,'+[Convert]::ToBase64String($frames['32'])
$data='data:image/png;base64,'+[Convert]::ToBase64String($frames['128'])
foreach($rel in 'studio_ui.html','mobile\phone.html','..\散热平衡预览.html'){
    $path=Join-Path $base $rel
    $html=[IO.File]::ReadAllText($path)
    $html=[regex]::Replace($html,'(?<=data-owner-icon src=")[^"]+',$data)
    $html=[regex]::Replace($html,'(?<=data-owner-tab href=")[^"]+',$tab)
    if(!$html.Contains($tab)){throw "Missing favicon slot: $rel"}
    if(!$html.Contains($data)){throw "Missing avatar slot: $rel"}
    [IO.File]::WriteAllText($path,$html,[Text.UTF8Encoding]::new($false))
}