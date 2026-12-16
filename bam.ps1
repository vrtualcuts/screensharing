$ErrorActionPreference = "SilentlyContinue"
$Host.UI.RawUI.WindowTitle = "made with love by vrtualcuts"

function Get-Signature {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return "File Was Not Found"
    }

    try {
        $status = (Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop).Status
        switch ($status) {
            "Valid"      { return "Valid Signature" }
            "NotSigned"  { return "Invalid Signature (NotSigned)" }
            "HashMismatch" { return "Invalid Signature (HashMismatch)" }
            "NotTrusted" { return "Invalid Signature (NotTrusted)" }
            default      { return "Invalid Signature ($status)" }
        }
    }
    catch {
        return "Invalid Signature (UnknownError)"
    }
}

function Get-BamVolumeMap {
    $volumeMap = @{}

    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady) {
            continue
        }

        $driveRoot = $drive.RootDirectory.FullName
        $output = & "$env:SystemRoot\System32\querydosdevice.exe" $driveRoot.Substring(0, 2) 2>$null
        if ($LASTEXITCODE -eq 0 -and $output) {
            $device = ($output | Select-Object -First 1).Trim()
            if ($device -match '^\\Device\\HarddiskVolume\d+$') {
                $volumeMap[$device] = $driveRoot.TrimEnd('\')
            }
        }
    }

    return $volumeMap
}

function Convert-BamPath {
    param(
        [Parameter(Mandatory)]
        [string]$BamPath,

        [Parameter(Mandatory)]
        [hashtable]$VolumeMap
    )

    $value = $BamPath.Trim()
    if ($value.StartsWith("\??\", [StringComparison]::OrdinalIgnoreCase)) {
        $value = $value.Substring(4)
    }

    if ($value.StartsWith("\Device\", [StringComparison]::OrdinalIgnoreCase)) {
        foreach ($device in $VolumeMap.Keys) {
            if ($value.StartsWith($device, [StringComparison]::OrdinalIgnoreCase)) {
                $suffix = $value.Substring($device.Length)
                return [System.IO.Path]::GetFullPath(
                    ($VolumeMap[$device].TrimEnd('\') + $suffix)
                )
            }
        }

        return $null
    }

    if ([System.IO.Path]::IsPathRooted($value)) {
        try {
            return [System.IO.Path]::GetFullPath($value)
        }
        catch {
            return $null
        }
    }

    return $null
}

Clear-Host

Write-Host "";
Write-Host "";
Write-Host -ForegroundColor Red "   ██████╗ ███████╗██████╗     ██╗      ██████╗ ████████╗██╗   ██╗███████╗    ██████╗  █████╗ ███╗   ███╗";
Write-Host -ForegroundColor Red "   ██╔══██╗██╔════╝██╔══██╗    ██║     ██╔═══██╗╚══██╔══╝██║   ██║██╔════╝    ██╔══██╗██╔══██╗████╗ ████║";
Write-Host -ForegroundColor Red "   ██████╔╝█████╗  ██║  ██║    ██║     ██║   ██║   ██║   ██║   ██║███████╗    ██████╔╝███████║██╔████╔██║";
Write-Host -ForegroundColor Red "   ██╔══██╗██╔══╝  ██║  ██║    ██║     ██║   ██║   ██║   ██║   ██║╚════██║    ██╔══██╗██╔══██║██║╚██╔╝██║";
Write-Host -ForegroundColor Red "   ██║  ██║███████╗██████╔╝    ███████╗╚██████╔╝   ██║   ╚██████╔╝███████║    ██████╔╝██║  ██║██║ ╚═╝ ██║";
Write-Host -ForegroundColor Red "   ╚═╝  ╚═╝╚══════╝╚═════╝     ╚══════╝ ╚═════╝    ╚═╝    ╚═════╝ ╚══════╝    ╚═════╝ ╚═╝  ╚═╝╚═╝     ╚═╝";
Write-Host "";
Write-Host "";

function Test-Admin {;$currentUser = New-Object Security.Principal.WindowsPrincipal $([Security.Principal.WindowsIdentity]::GetCurrent());$currentUser.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator);}
if (!(Test-Admin)) {
    Write-Warning "Please Run This Script as Admin."
    Start-Sleep 10
    Exit
}

$sw = [Diagnostics.Stopwatch]::StartNew()

if (!(Get-PSDrive -Name HKLM -PSProvider Registry)){
    Try{New-PSDrive -Name HKLM -PSProvider Registry -Root HKEY_LOCAL_MACHINE}
    Catch{Write-Warning "Error Mounting HKEY_Local_Machine"}
}
$bv = ("bam", "bam\State")
Try{$Users = foreach($ii in $bv){Get-ChildItem -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($ii)\UserSettings\" | Select-Object -ExpandProperty PSChildName}}
Catch{
    Write-Warning "Error Parsing BAM Key. Likely unsupported Windows Version"
    Exit
}
$rpath = @("HKLM:\SYSTEM\CurrentControlSet\Services\bam\","HKLM:\SYSTEM\CurrentControlSet\Services\bam\state\")

$UserTime = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation").TimeZoneKeyName
$UserBias = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation").ActiveTimeBias
$UserDay = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation").DaylightBias
$Bias = $UserBias / 60
$Day = $UserDay / 60

$VolumeMap = Get-BamVolumeMap
$SignatureCache = @{}
$SeenEntries = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)

$Bam = foreach ($Sid in $Users) {
    $User = ""
    try {
        $objSID = [System.Security.Principal.SecurityIdentifier]::new($Sid)
        $User = $objSID.Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        $User = ""
    }

    foreach ($rp in $rpath) {
        $UserSettingsPath = Join-Path -Path $rp -ChildPath "UserSettings\$Sid"
        $BamItems = Get-Item -LiteralPath $UserSettingsPath -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty Property

        if (-not $BamItems) {
            continue
        }

        Write-Host -ForegroundColor Red "Extracting " -NoNewLine
        Write-Host -ForegroundColor Blue $UserSettingsPath

        foreach ($Item in $BamItems) {
            if ([string]::IsNullOrWhiteSpace($Item)) {
                continue
            }

            $Key = Get-ItemProperty -LiteralPath $UserSettingsPath -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty $Item

            if ($null -eq $Key -or $Key.Length -ne 24) {
                continue
            }

            $Hex = [System.BitConverter]::ToString($Key[7..0]) -replace "-", ""
            try {
                $FileTime = [Convert]::ToInt64($Hex, 16)
                $ExecutionUtc = [DateTime]::FromFileTimeUtc($FileTime)
                $ExecutionLocal = [DateTime]::FromFileTime($FileTime)
            }
            catch {
                continue
            }

            $path = Convert-BamPath -BamPath $Item -VolumeMap $VolumeMap
            if ([string]::IsNullOrWhiteSpace($path)) {
                continue
            }

            $duplicateKey = "$Sid|$ExecutionUtc|$path"
            if (-not $SeenEntries.Add($duplicateKey)) {
                continue
            }

            $application = [System.IO.Path]::GetFileName($path)
            if ([string]::IsNullOrWhiteSpace($application)) {
                $application = $Item
            }

            if ($SignatureCache.ContainsKey($path)) {
                $sig = $SignatureCache[$path]
            }
            else {
                $sig = Get-Signature -FilePath $path
                $SignatureCache[$path] = $sig
            }

            [PSCustomObject]@{
                'Examiner Time' = $ExecutionLocal.ToString("yyyy-MM-dd HH:mm:ss")
                'Last Execution Time (UTC)' = $ExecutionUtc.ToString("yyyy-MM-dd HH:mm:ss")
                'Last Execution User Time' = $ExecutionUtc.AddMinutes(-$UserBias).ToString("yyyy-MM-dd HH:mm:ss")
                Application = $application
                Path = $path
                Signature = $sig
                User = $User
                SID = $Sid
                Regpath = $rp
            }
        }
    }
}

$Bam | Out-GridView -PassThru -Title "BAM key entries $($Bam.count)  - User TimeZone: ($UserTime) -> ActiveBias: ( $Bias) - DayLightTime: ($Day)"

$sw.stop()
$t = $sw.Elapsed.TotalMinutes
Write-Host ""
Write-Host "Elapsed Time $t Minutes" -ForegroundColor Red
