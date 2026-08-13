$root = Split-Path -Parent $MyInvocation.MyCommand.Definition
Write-Host "Root: $root"

# File patterns to update
$patterns = @('*.dart','*.yaml','*.yml','*.xml','*.plist','*.kts','*.gradle','*.pbxproj','*.json','*.sh','*.md','*.txt','*.rc')

# Exclude directories
$excludes = @('build','.dart_tool','.git','ios/Pods','ios/Flutter/Flutter.framework','macos/Flutter','windows/flutter','linux/flutter','build')

function Should-Exclude($file){
    foreach($ex in $excludes){
        if($file -like "*$ex*") { return $true }
    }
    return $false
}

function Replace-InFile($file, $old, $new){
    try{
        $text = Get-Content $file -Raw -ErrorAction Stop
        if($text -match [regex]::Escape($old)){
            $newText = $text -replace [regex]::Escape($old), $new
            Set-Content -Path $file -Value $newText
            Write-Host "Updated: $file"
        }
    } catch {
        Write-Host "Skip: $file ($_ )"
    }
}

# Replacements
$repls = @(
    # pubspec/package
    @{old='name: fluffychat'; new='name: coclinic'},
    @{old='package:fluffychat'; new='package:coclinic'},

    # bundle and application IDs and URL schemes
    @{old='im.fluffychat'; new='com.coclinic'},
    @{old='chat.fluffy.fluffychat'; new='com.coclinic'},
    @{old='fluffychat'; new='coclinic'}
)

# Iterate files
Get-ChildItem -Path $root -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
    $file = $_.FullName -replace '\\','/'
    if(Should-Exclude($file)) { return }
    foreach($pat in $patterns){
        if($_.Name -like $pat){
            foreach($r in $repls){
                Replace-InFile -file $_.FullName -old $r.old -new $r.new
            }
            break
        }
    }
}

# Rename iOS share extension folder if exists
$oldShare = Join-Path $root 'ios/FluffyChat Share'
$newShare = Join-Path $root 'ios/CoClinic Share'
if(Test-Path $oldShare){
    Rename-Item -LiteralPath $oldShare -NewName 'CoClinic Share' -Force
    Write-Host "Renamed folder: $oldShare -> $newShare"
}

Write-Host "Done replacements (check for remaining manual edits)."