param(
    [string]$Qs = 'C:\Users\HWT\Desktop\oppo_tools\qf\QSaharaServer.exe',
    [string]$Loader = 'C:\Users\HWT\Desktop\oppo_tools\fw\carve\cand_63963648_4154704.bin',
    [string]$OutDir = 'C:\Users\HWT\Desktop\oppo_tools\fw'
)

$log = Join-Path $OutDir 'flash_watch.txt'
function Log($m) { (Get-Date -Format 'HH:mm:ss.fff') + ' ' + $m | Add-Content -LiteralPath $log -Encoding utf8 }

Log "=== watch start (retry mode) ==="
$end = (Get-Date).AddMinutes(20)
$prevPresent = $true
$attempt = 0

while ((Get-Date) -lt $end -and $attempt -lt 6) {
    $dev = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -match 'VID_05C6&PID_9008' }
    $present = [bool]$dev

    if (-not $present) {
        if ($prevPresent) { Log "device absent (unplugged)" }
        $prevPresent = $false
        Start-Sleep -Milliseconds 40
        continue
    }

    if (-not $prevPresent) {
        $port = ([System.IO.Ports.SerialPort]::getportnames() | Select-Object -First 1)
        if ($port) {
            $attempt++
            Log "attempt $attempt : EDL up on $port -> launching QSaharaServer"
            $outFile = Join-Path $OutDir ("qsahara_a{0}_{1}.txt" -f $attempt, (Get-Date -Format 'HHmmss'))
            $errFile = $outFile + '.err'
            $p = Start-Process -FilePath $Qs `
                -ArgumentList @('-p', "\\.\$port", '-s', "13:$Loader", '-v', '2') `
                -RedirectStandardOutput $outFile -RedirectStandardError $errFile `
                -PassThru -WindowStyle Hidden
            $p.WaitForExit(150000) | Out-Null
            $code = if ($p.HasExited) { $p.ExitCode } else { 'timeout' }
            Log "attempt $attempt exit=$code"
            (Get-Content -LiteralPath $outFile -ErrorAction SilentlyContinue) | ForEach-Object { Log ("  > " + $_) }
            if ($code -eq 0) { Log "SUCCESS: programmer accepted by device"; break }
            Log "attempt $attempt failed, waiting for next power cycle"
        }
        $prevPresent = $true
    }
    Start-Sleep -Milliseconds 40
}
Log "=== watch end ==="
