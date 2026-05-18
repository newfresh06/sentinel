param(
    [int]$Parallel = 50,
    [int]$DelayMs = 0,
    [string]$OutFile = "rare-codes.txt",
    [string]$IgnoreText = "20% OFF Accessoires",
    [int]$RefreshMs = 250
)

# === Tuning .NET : sans ca, plafond a 2 connexions par host ===
[System.Net.ServicePointManager]::DefaultConnectionLimit = 1000
[System.Net.ServicePointManager]::Expect100Continue = $false
[System.Net.ServicePointManager]::UseNagleAlgorithm = $false
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 -bor [System.Net.SecurityProtocolType]::Tls13
Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue

$url = "https://app.trytadapp.com/getDiscountCode?widget_id=6a0575aa183dc8d427125f4f"

# Force-cree le ServicePoint et bump sa limite (DefaultConnectionLimit ne s'applique pas
# toujours quand un ServicePoint existe deja - cas frequent en PS 5.1)
$sp = [System.Net.ServicePointManager]::FindServicePoint([Uri]$url)
$sp.ConnectionLimit = 1000
Write-Host "ServicePoint ConnectionLimit reel : $($sp.ConnectionLimit)" -ForegroundColor DarkGray

$sync = [hashtable]::Synchronized(@{
    attempts = [long]0
    ignored  = [long]0
    rare     = [long]0
    errors   = [long]0
    newRares = [System.Collections.Generic.Queue[psobject]]::new()
    stop     = $false
})

# HttpClient partage (best practice .NET)
$httpClient = New-Object System.Net.Http.HttpClient
$httpClient.Timeout = [TimeSpan]::FromSeconds(10)
$httpClient.DefaultRequestHeaders.ConnectionClose = $false

$pool = [runspacefactory]::CreateRunspacePool(1, $Parallel)
$pool.Open()

$worker = {
    param($url, $ignoreText, $sync, $delayMs, $client)
    while (-not $sync.stop) {
        try {
            $body = $client.GetStringAsync($url).GetAwaiter().GetResult()
            $resp = $body | ConvertFrom-Json
            [System.Threading.Monitor]::Enter($sync.SyncRoot)
            try {
                $sync.attempts++
                if ($resp.text -eq $ignoreText) {
                    $sync.ignored++
                } else {
                    $sync.rare++
                    $sync.newRares.Enqueue($resp)
                }
            } finally { [System.Threading.Monitor]::Exit($sync.SyncRoot) }
        } catch {
            [System.Threading.Monitor]::Enter($sync.SyncRoot)
            try { $sync.attempts++; $sync.errors++ }
            finally { [System.Threading.Monitor]::Exit($sync.SyncRoot) }
        }
        if ($delayMs -gt 0) { Start-Sleep -Milliseconds $delayMs }
    }
}

$jobs = @()
for ($i = 0; $i -lt $Parallel; $i++) {
    $ps = [powershell]::Create()
    $ps.RunspacePool = $pool
    [void]$ps.AddScript($worker).AddArgument($url).AddArgument($IgnoreText).AddArgument($sync).AddArgument($DelayMs).AddArgument($httpClient)
    $jobs += [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke() }
}

$start = Get-Date
Write-Host ""
Write-Host "Chasse parallele : $Parallel workers, delay=${DelayMs}ms" -ForegroundColor Cyan
Write-Host "Ignore : '$IgnoreText'" -ForegroundColor DarkGray
Write-Host "Sortie : $OutFile" -ForegroundColor DarkGray
Write-Host "Ctrl+C pour arreter" -ForegroundColor DarkGray
Write-Host ""

$lastLineLen = 0
try {
    while ($true) {
        Start-Sleep -Milliseconds $RefreshMs

        $rares = @()
        [System.Threading.Monitor]::Enter($sync.SyncRoot)
        try {
            while ($sync.newRares.Count -gt 0) { $rares += $sync.newRares.Dequeue() }
            $a = $sync.attempts; $ig = $sync.ignored; $rr = $sync.rare; $er = $sync.errors
        } finally { [System.Threading.Monitor]::Exit($sync.SyncRoot) }

        if ($rares.Count -gt 0) {
            if ($lastLineLen -gt 0) { Write-Host ("`r" + (" " * $lastLineLen) + "`r") -NoNewline }
            foreach ($r in $rares) {
                $json = $r | ConvertTo-Json -Compress
                Add-Content -Path $OutFile -Value $json -Encoding utf8
                Write-Host ">>> RARE <<< $json" -ForegroundColor Magenta
                [console]::beep(1000, 300)
            }
            $lastLineLen = 0
        }

        $elapsed = (Get-Date) - $start
        $rate = if ($elapsed.TotalSeconds -gt 0) { [math]::Round($a / $elapsed.TotalSeconds, 1) } else { 0 }
        $line = "essais={0}  ignores={1}  rares={2}  erreurs={3}  ({4} req/s)" -f $a, $ig, $rr, $er, $rate
        $pad = ""
        if ($line.Length -lt $lastLineLen) { $pad = " " * ($lastLineLen - $line.Length) }
        Write-Host ("`r" + $line + $pad) -NoNewline -ForegroundColor Cyan
        $lastLineLen = $line.Length
    }
}
finally {
    $sync.stop = $true
    Write-Host "`nArret en cours..." -ForegroundColor Yellow
    foreach ($j in $jobs) {
        try { $j.PS.Stop() } catch {}
        try { $j.PS.Dispose() } catch {}
    }
    try { $pool.Close(); $pool.Dispose() } catch {}
    try { $httpClient.Dispose() } catch {}

    $elapsed = (Get-Date) - $start
    Write-Host ""
    Write-Host "=== Stop ===" -ForegroundColor Cyan
    Write-Host "Duree    : $($elapsed.ToString('hh\:mm\:ss'))"
    Write-Host "Essais   : $($sync.attempts)"
    Write-Host "Ignores  : $($sync.ignored)"
    Write-Host "Rares    : $($sync.rare)"
    Write-Host "Erreurs  : $($sync.errors)"
}
