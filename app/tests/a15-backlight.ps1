# Only evaluate the isolated read function against simulated Dell BIOS attributes.
$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '..\Collect-Ymcc.ps1'
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
if($errors.Count){throw $errors[0].Message}
$fn=$ast.Find({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-A15BacklightOptions'},$false)
. ([scriptblock]::Create($fn.Extent.Text))
function Get-CimInstance($Namespace,$ClassName,$Property,$Filter,$OperationTimeoutSec,$ErrorAction){
    if($ClassName -ne 'EnumerationAttribute' -or $Filter -notmatch 'KeyboardIllumination' -or $Namespace -ne 'root\dcim\sysman\biosattributes'){throw 'unexpected query'}
    if($script:denied){throw 'unavailable'}
    return $script:fixture
}
$entry=@{AttributeName='KeyboardIllumination';CurrentValue='Dim';PossibleValue=@('Disabled','Dim','Bright')}
$fixture=@($entry,@{AttributeName='KeyboardBacklightTimeout';CurrentValue='10 seconds';PossibleValue=@('10 seconds')})
$info=Get-A15BacklightOptions
if($info.state -ne 'listed' -or $info.current -ne 'Dim' -or ($info.options -join '/') -cne 'Disabled/Dim/Bright'){throw 'option list'}
'PASS listed firmware choices only'
$entry.PossibleValue=@('Off','Bright','Bright')
$info=Get-A15BacklightOptions
if($info.options.Count -ne 2 -or $null -ne $info.current){throw 'unexpected level'}
'PASS no inferred middle or current level'
$fixture=@($entry,$entry)
if((Get-A15BacklightOptions).state -ne 'unavailable'){throw 'duplicate'}
$fixture=@()
if((Get-A15BacklightOptions).state -ne 'unavailable'){throw 'empty'}
$denied=$true
if((Get-A15BacklightOptions).state -ne 'unavailable'){throw 'missing provider'}
'PASS absence, duplicates or access denial remain unknown'
