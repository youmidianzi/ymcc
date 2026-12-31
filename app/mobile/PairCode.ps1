# Fixed-size QR for the local pairing URL. Version 3, byte mode, level M, mask 0.
# Tables: https://www.thonky.com/qr-code-tutorial/error-correction-table
#         https://www.thonky.com/qr-code-tutorial/format-version-tables
#         https://www.thonky.com/qr-code-tutorial/alignment-pattern-locations
function New-PairCode([string]$url){
    if($url -cnotmatch '\Ahttps://[a-z0-9.-]+:[0-9]+/(?:#[0-9]{8})?\z' -or $url.Length -gt 42){throw 'Invalid pairing URL'}
    $data=[Text.Encoding]::ASCII.GetBytes($url)
    $words=New-Object int[] 70
    $words[0]=64 -bor ($data.Length -shr 4)
    $carry=($data.Length -band 15) -shl 4
    for($i=0;$i -lt $data.Length;$i++){
        $words[$i+1]=$carry -bor ($data[$i] -shr 4)
        $carry=([int]$data[$i] -band 15) -shl 4
    }
    $words[$i+1]=$carry
    $pad=236
    for($j=$i+2;$j -lt 44;$j++){$words[$j]=$pad;$pad=$pad -bxor 253}

    # QR error correction, one block containing 44 data and 26 parity bytes.
    $exp=New-Object int[] 512;$log=New-Object int[] 256
    $v=1
    for($i=0;$i -lt 255;$i++){
        $exp[$i]=$exp[$i+255]=$v;$log[$v]=$i
        $v=$v -shl 1
        if($v -ge 256){$v=$v -bxor 285}
    }
    $poly=New-Object int[] 27;$poly[0]=1
    for($i=0;$i -lt 26;$i++){
        for($j=$i+1;$j -ge 1;$j--){
            if($poly[$j-1]){$poly[$j]=$poly[$j] -bxor $exp[$log[$poly[$j-1]]+$i]}
        }
    }
    $work=$words.Clone()
    for($i=0;$i -lt 44;$i++){
        $v=$work[$i]
        if($v){
            for($j=1;$j -le 26;$j++){
                if($poly[$j]){$work[$i+$j]=$work[$i+$j] -bxor $exp[$log[$v]+$log[$poly[$j]]]}
            }
        }
    }
    for($i=44;$i -lt 70;$i++){$words[$i]=$work[$i]}

    # Coordinates are [x,y]. Unassigned cells are reserved for encoded data.
    $grid=New-Object 'object[,]' 29,29
    for($i=0;$i -lt 29;$i++){$grid[$i,6]=$grid[6,$i]=1-($i%2)}
    foreach($center in @(@(3,3),@(25,3),@(3,25),@(22,22))){
        $align=$center[0] -eq 22
        $radius=if($align){2}else{4}
        for($dx=-$radius;$dx -le $radius;$dx++){
            for($dy=-$radius;$dy -le $radius;$dy++){
                $x=$center[0]+$dx;$y=$center[1]+$dy
                if($x -lt 0 -or $y -lt 0 -or $x -ge 29 -or $y -ge 29){continue}
                $r=[Math]::Max([Math]::Abs($dx),[Math]::Abs($dy))
                $grid[$x,$y]=if($align){[int]($r -ne 1)}else{[int]($r -eq 3 -or $r -lt 2)}
            }
        }
    }
    $format=0x5412
    $axis=@(0,1,2,3,4,5,7,8)
    for($i=0;$i -le 7;$i++){
        $grid[8,$axis[$i]]=$grid[(28-$i),8]=($format -shr $i) -band 1
        if($i -lt 7){$grid[$axis[$i],8]=$grid[8,(28-$i)]=($format -shr (14-$i)) -band 1}
    }
    $grid[8,21]=1
    $idx=0;$up=$true
    for($right=28;$right -gt 0;$right-=2){
        if($right -eq 6){$right--}
        for($row=0;$row -lt 29;$row++){
            $y=if($up){28-$row}else{$row}
            for($x=$right;$x -ge $right-1;$x--){
                if($null -ne $grid[$x,$y]){continue}
                $bit=0
                if($idx -lt 560){$bit=($words[($idx -shr 3)] -shr (7-($idx%8))) -band 1}
                $grid[$x,$y]=$bit -bxor (1-(($x+$y)%2))
                $idx++
            }
        }
        $up=!$up
    }
    if($idx -ne 567){throw 'Incorrect QR length'}
    $bmp=[Drawing.Bitmap]::new(222,222)
    $g=[Drawing.Graphics]::FromImage($bmp)
    try{
        $g.Clear([Drawing.Color]::White)
        for($x=0;$x -lt 29;$x++){
            for($y=0;$y -lt 29;$y++){
                if($grid[$x,$y]){$g.FillRectangle([Drawing.Brushes]::Black,($x+4)*6,($y+4)*6,6,6)}
            }
        }
    }finally{$g.Dispose()}
    return $bmp
}
