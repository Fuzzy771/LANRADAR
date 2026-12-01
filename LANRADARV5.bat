@echo off
setlocal
title LANRADAR v5 FINAL // Live Network & TrueNAS Radar
set "LANRADAR_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='###'+'LANRADAR_BLOCK'+'###'; $raw=[IO.File]::ReadAllText($env:LANRADAR_SELF,[Text.Encoding]::UTF8); $p=$raw -split $d; $EmbeddedHtml=$p[2].Trim(); Invoke-Expression $p[1]"
pause
exit /b
###LANRADAR_BLOCK###
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$HtmlBytes = [Text.Encoding]::UTF8.GetBytes($EmbeddedHtml)

try {
    Add-Type -TypeDefinition @"
using System;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;
public static class LanRadarTls {
    public static bool AcceptAll(object s, X509Certificate c, X509Chain ch, SslPolicyErrors e) { return true; }
}
"@ -ErrorAction SilentlyContinue
} catch {}

$WebProbeModule = @'
$KnownAppPorts = @(443,80,81,445,2283,3000,3001,5000,7575,7878,8000,8006,8053,8080,8081,8096,8123,8200,8384,8765,8989,9000,9001,9090,9443,9696,11434,20720)
$FallbackPortNames = @{
    81="Nginx Proxy Manager"; 2283="Immich"; 3001="Uptime Kuma"; 7575="Homarr"
    7878="Radarr"; 8006="Proxmox VE"; 8096="Jellyfin"; 8123="Home Assistant"
    8765="Speedtest Tracker"; 8989="Sonarr"; 9000="Portainer"; 9090="Prometheus"
    9443="Portainer"; 9696="Prowlarr"; 11434="Ollama AI"; 20720="Pi-hole"
}
$AppSigRules = @(
    @{ rx='TrueNAS|ixsystems|/ui/sessions/signin'; name='TrueNAS UI' }
    @{ rx='Jellyfin|/web/index\.html'; name='Jellyfin' }
    @{ rx='Immich|immich-app'; name='Immich' }
    @{ rx='Nextcloud|/apps/dashboard|/status\.php'; name='Nextcloud' }
    @{ rx='Homarr|homarr'; name='Homarr' }
    @{ rx='Uptime Kuma|uptime-kuma'; name='Uptime Kuma' }
    @{ rx='AdGuard Home'; name='AdGuard Home' }
    @{ rx='Pi-hole|/admin/login\.php'; name='Pi-hole' }
    @{ rx='Nginx Proxy Manager'; name='Nginx Proxy Manager' }
    @{ rx='Vaultwarden|Bitwarden'; name='Vaultwarden' }
    @{ rx='Speedtest Tracker'; name='Speedtest Tracker' }
    @{ rx='Open WebUI'; name='Open WebUI' }
    @{ rx='Ollama is running'; name='Ollama AI' }
    @{ rx='Portainer'; name='Portainer' }
    @{ rx='Proxmox Virtual Environment|pve2'; name='Proxmox VE' }
    @{ rx='Home Assistant|hassio'; name='Home Assistant' }
    @{ rx='Grafana'; name='Grafana' }
    @{ rx='Prometheus Time Series'; name='Prometheus' }
    @{ rx='qBittorrent'; name='qBittorrent' }
    @{ rx='Prowlarr'; name='Prowlarr' }
    @{ rx='Radarr'; name='Radarr' }
    @{ rx='Sonarr'; name='Sonarr' }
    @{ rx='Syncthing'; name='Syncthing' }
    @{ rx='Plex Media Server'; name='Plex' }
    @{ rx='CasaOS'; name='CasaOS' }
    @{ rx='ZimaOS'; name='ZimaOS' }
    @{ rx='Dockge'; name='Dockge' }
    @{ rx='File Browser|FileBrowser'; name='FileBrowser' }
    @{ rx='Paperless-ngx'; name='Paperless-ngx' }
)

function Test-TcpList($ip, $ports, $timeoutMs = 240) {
    $jobs = New-Object Collections.ArrayList
    $tasks = New-Object Collections.ArrayList
    foreach ($p in $ports) {
        $c = [Net.Sockets.TcpClient]::new()
        $t = $c.ConnectAsync($ip, $p)
        [void]$jobs.Add(@{ port = $p; client = $c; task = $t })
        [void]$tasks.Add($t)
    }
    if ($tasks.Count -gt 0) {
        try {
            $arr = [Threading.Tasks.Task[]]$tasks.ToArray([Threading.Tasks.Task])
            [void][Threading.Tasks.Task]::WhenAll($arr).Wait($timeoutMs)
        } catch {}
    }
    $open = New-Object Collections.ArrayList
    foreach ($j in $jobs) {
        try { if ($j.task.Status -eq "RanToCompletion" -and $j.client.Connected) { [void]$open.Add($j.port) } }
        catch {} finally { try { $j.client.Close(); $j.client.Dispose() } catch {} }
    }
    return @($open | Sort-Object)
}

function Read-HttpRaw($ip, $port, $reqPath, $useTls) {
    $client = $null
    try {
        $client = [Net.Sockets.TcpClient]::new()
        if (-not $client.ConnectAsync($ip, $port).Wait(220) -or -not $client.Connected) { return $null }
        $io = $client.GetStream(); $io.ReadTimeout = 260; $io.WriteTimeout = 220
        if ($useTls -and ([Management.Automation.PSTypeName]'LanRadarTls').Type) {
            $cb = [Net.Security.RemoteCertificateValidationCallback]([LanRadarTls]::AcceptAll)
            $ssl = [Net.Security.SslStream]::new($io, $false, $cb)
            $ssl.ReadTimeout = 260; $ssl.WriteTimeout = 220
            $ssl.AuthenticateAsClient($ip)
            $io = $ssl
        }
        $hostHdr = "${ip}:${port}"
        $req = [Text.Encoding]::ASCII.GetBytes("GET $reqPath HTTP/1.1`r`nHost: $hostHdr`r`nUser-Agent: Mozilla/5.0`r`nAccept: text/html,*/*`r`nConnection: close`r`n`r`n")
        $io.Write($req, 0, $req.Length); $io.Flush()
        $ms = New-Object IO.MemoryStream; $buf = New-Object byte[] 2048
        $deadline = [DateTime]::UtcNow.AddMilliseconds(340)
        while ($ms.Length -lt 8192 -and [DateTime]::UtcNow -lt $deadline) {
            try { $n = $io.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $ms.Write($buf, 0, $n) } catch { break }
        }
        if ($ms.Length -eq 0) { return $null }
        $raw = [Text.Encoding]::UTF8.GetString($ms.ToArray())
        $code = if ($raw -match '^HTTP/\d\.\d\s+(\d{3})') { [int]$matches[1] } else { 0 }
        $loc = if ($raw -match '(?im)^Location:\s*([^\r\n]+)') { $matches[1].Trim() } else { "" }
        return @{ code = $code; location = $loc; raw = $raw; tls = $useTls }
    } catch { return $null } finally { if ($client) { try { $client.Close(); $client.Dispose() } catch {} } }
}

function Match-AppSig($raw, $loc) {
    $all = "$loc `n $raw"
    foreach ($r in $AppSigRules) { if ($all -match $r.rx) { return $r.name } }
    return ""
}

function Inspect-WebService($ip, $port) {
    $tls = ($port -in @(443, 8006, 9443))
    $res = Read-HttpRaw $ip $port "/" $tls
    if (-not $res) { return $null }
    if (-not $tls -and $res.code -eq 400 -and $res.raw -match 'plain HTTP request was sent to HTTPS') {
        $res = Read-HttpRaw $ip $port "/" $true
        if (-not $res) { return $null }
    }
    if ($res.code -eq 0) { return $null }

    # Port 80 przekierowujacy na HTTPS (eliminuje falszywa usluge "302 Found")
    if ($port -eq 80 -and $res.code -in @(301,302,307,308) -and $res.location -match '^https://') {
        $sig80 = Match-AppSig $res.raw $res.location
        return @{ skip = $true; isTrueNas = ($sig80 -eq "TrueNAS UI") }
    }

    $sig = Match-AppSig $res.raw $res.location
    $hops = 0
    while (-not $sig -and $hops -lt 2 -and $res.code -in @(301,302,303,307,308) -and $res.location) {
        $hops++
        $np = if ($res.location.StartsWith("/")) { $res.location } elseif ($res.location -match "^https?://[^/]+(/.*)$") { $matches[1] } else { "" }
        if (-not $np) { break }
        $rNext = Read-HttpRaw $ip $port $np $res.tls
        if (-not $rNext) { break }
        $sig = Match-AppSig $rNext.raw $rNext.location
        $res = $rNext
    }

    $proto = if ($res.tls) { "https" } else { "http" }
    $url = "${proto}://${ip}:${port}"
    if ($sig) { return @{ skip = $false; name = $sig; url = $url; port = $port; isTrueNas = ($sig -eq "TrueNAS UI") } }

    if ($res.raw -match '(?is)<title[^>]*>\s*([^<]{2,34}?)\s*</title>') {
        $ti = ($matches[1] -replace '\s+', ' ').Trim()
        if ($ti -notmatch '(?i)^(\d{3}\b|found$|moved|redirect|bad request|unauthorized|forbidden|not found|error|bad gateway|service unavailable|welcome to nginx|apache|index of|login|sign in|home|index|document|untitled|loading|400 the plain)') {
            return @{ skip = $false; name = $ti; url = $url; port = $port; isTrueNas = ($ti -match 'TrueNAS') }
        }
    }
    if ($FallbackPortNames.ContainsKey($port) -and $res.code -in @(200,301,302,401)) {
        return @{ skip = $false; name = $FallbackPortNames[$port]; url = $url; port = $port; isTrueNas = $false }
    }
    return $null
}

function Scan-HostServices($ip, $nameHint, $forceDeep) {
    $isTrueNas = ($nameHint -match 'truenas|freenas')
    $quickHits = Test-TcpList $ip @(443,80,445,22,8096,8006,2283,7575,3001,3000,81,9000) 160
    if ($quickHits.Count -eq 0 -and -not $isTrueNas -and -not $forceDeep) { return @{ isTrueNas = $false; services = @() } }

    $pre = @{}
    foreach ($pw in @($quickHits | Where-Object { $_ -in @(443, 80) })) {
        $insp = Inspect-WebService $ip $pw
        if ($insp) { $pre[$pw] = $insp; if ($insp.isTrueNas) { $isTrueNas = $true } }
    }

    $isSrv = $forceDeep -or $isTrueNas -or ($nameHint -match 'server|serwer|homelab|proxmox|optiplex|thinkcentre|ubuntu|debian|docker|nas') -or ($quickHits -contains 22) -or ($quickHits -contains 8096) -or ($quickHits -contains 8006) -or ($quickHits -contains 2283) -or ($quickHits -contains 7575) -or ($quickHits -contains 3001) -or ($quickHits -contains 9000)
    if (-not $isSrv) { return @{ isTrueNas = $false; services = @() } }

    $scanPorts = if ($isTrueNas -or $forceDeep) { $KnownAppPorts + (30000..30250) } else { $KnownAppPorts }
    $openPorts = Test-TcpList $ip $scanPorts $(if ($forceDeep) { 460 } else { 360 })

    $services = New-Object Collections.ArrayList
    $seen = New-Object Collections.Generic.HashSet[string]
    $ordered = @($openPorts | Sort-Object { if ($_ -eq 443) { -1 } else { $_ } })

    foreach ($p in $ordered) {
        if ($p -eq 445) {
            if ($seen.Add("SMB / Dyski sieciowe")) { [void]$services.Add([ordered]@{ name = "SMB / Dyski sieciowe"; url = ""; port = 445 }) }
            continue
        }
        $info = if ($pre.ContainsKey($p)) { $pre[$p] } else { Inspect-WebService $ip $p }
        if (-not $info) { continue }
        if ($info.isTrueNas) { $isTrueNas = $true }
        if (-not $info.skip -and $seen.Add($info.name)) {
            [void]$services.Add([ordered]@{ name = $info.name; url = $info.url; port = $p })
        }
    }
    return @{ isTrueNas = $isTrueNas; services = @($services) }
}
'@

Invoke-Expression $WebProbeModule

$Shared = [hashtable]::Synchronized(@{
    Lock = New-Object object; Stop = $false; ScanRequested = $true; Scanning = $false
    SpeedMode = "normal"; Progress = 0; Stage = "Uruchamianie silnika..."
    LocalIp = "127.0.0.1"; Gateway = "192.168.1.1"; Subnet = "192.168.1.0/24"
    ScanCount = 0; LastDuration = 0.0; Devices = @{}
    Probes = New-Object Collections.ArrayList; ProbeSeq = 0
})

$ScannerScript = {
    param($S, $WebMod)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-Expression $WebMod

    $OuiGroups = @"
Dell=8C:EC:4B,A4:4C:C8,F8:B1:56,D4:BE:D9,18:66:DA,B0:83:FE,00:14:22,F0:4D:A2,00:21:9B,D0:67:E5,5C:26:0A,B8:AC:6F
Lenovo=54:EE:75,98:FA:9B,00:21:CC,C8:5B:76,60:D9:C7,E8:6A:64,70:5A:0F,48:2A:E3
HP=3C:D9:2B,B4:B5:2F,10:1F:74,D8:9D:67,00:1A:4B,A0:1D:48
ASUS=04:D4:C4,2C:FD:A1,70:8B:CD,1C:87:2C,F8:32:E4,38:D5:47,08:60:6E,50:46:5D,B0:6E:BF
MSI=4C:CC:6A,D8:CB:8A,00:D8:61,2C:F0:5D
Gigabyte=B4:2E:99,00:24:1D,1C:1B:0D,D8:5E:D3,74:D4:35
ASRock=D0:50:99,70:85:C2,A8:A1:59
Acer=00:1E:68,C0:98:79
Intel=00:1B:21,3C:A9:F4,A0:36:9F,68:05:CA
Realtek=00:E0:4C,52:54:AB,00:13:3B
TP-Link=50:C7:BF,C0:25:E9,98:DA:C4,AC:84:C6,14:EB:B6,B0:BE:76,E8:48:B8,54:AF:97,1C:3B:F3,60:32:B1,F4:F2:6D,D8:07:B6,30:B5:C2,C4:E9:84,B0:4E:26,3C:84:6A,90:9A:4A
Mercusys=A8:6E:84,9C:A2:F4,5C:E9:31
Halny / Fiber=00:0C:43,7C:D3:0A
MikroTik=E4:8D:8C,4C:5E:0C,D4:CA:6D,B8:69:F4,CC:2D:E0,48:A9:8A
Ubiquiti=74:83:C2,FC:EC:DA,DC:9F:DB,80:2A:A8,F0:9F:C2,68:D7:9A
Netgear=C0:3F:0E,A0:40:A0,28:C6:8E,E0:91:F5
D-Link=1C:7E:E5,B8:A3:86,28:10:7B
AVM Fritz!Box=38:10:D5,E0:28:6D,C8:0E:14
Huawei=00:1E:10,48:46:FB,70:72:3C,D4:6A:A8,E0:24:7F,88:28:B3,28:6E:D4
ZTE=54:22:F8,F4:6B:EF,CC:1A:FA
Cisco=00:1A:2B,00:1B:54
Tenda=C8:3A:35,CC:2D:21
Raspberry Pi=B8:27:EB,DC:A6:32,E4:5F:01,28:CD:C1,D8:3A:DD,2C:CF:67
Proxmox VE=BC:24:11
QEMU / KVM=52:54:00
VMware=00:50:56,00:0C:29,00:05:69
VirtualBox=08:00:27
Hyper-V=00:15:5D
Synology=00:11:32,90:09:D0,00:11:33
QNAP=24:5E:BE,00:08:9B
Supermicro=00:25:90,AC:1F:6B
Samsung=34:23:BA,5C:49:7D,8C:77:12,CC:07:AB,F4:42:8F,A0:CC:2B,B4:EF:39,D0:22:BE,94:35:0A,08:D4:2B,78:AB:BB,E4:92:FB,60:6B:BD,38:01:95,90:18:7C
Apple=00:1B:63,3C:07:54,A4:83:E7,F0:18:98,28:CF:E9,D0:81:7A,8C:85:90,F4:5C:89,AC:BC:32,78:4F:43,14:98:77,BC:52:B7,DC:A9:04,F0:D1:A9
Xiaomi=64:B4:73,78:11:DC,50:EC:50,28:6C:07,34:CE:00,7C:1D:D9,F8:A4:5F,9C:99:A0,B0:E2:35,AC:C1:EE,C4:0B:CB,E8:5A:8B,74:23:44,04:CF:8C
Google=F4:F5:D8,3C:5A:B4,54:60:09,D8:6C:63,A4:77:33
OnePlus=94:65:2D,C0:EE:FB
OPPO=88:C3:97,A4:3B:FA
Motorola=2C:5B:B8,CC:61:E5
Sony PlayStation=00:D9:D1,28:3F:69,F8:46:1C,70:9E:29,C8:63:F1,00:1F:A7,BC:60:A7
Microsoft Xbox=7C:ED:8D,60:45:BD,28:18:78
Nintendo=98:B6:E9,7C:BB:8A,E0:0C:7F,D8:6B:F7
LG Electronics=00:1C:62,A8:23:FE,38:8C:50,B8:1D:AA
Philips=00:09:DF,1C:5A:6B,00:17:88
Sonos=5C:AA:FD,94:9F:3E,78:28:CA
Amazon=FC:65:DE,68:54:FD,44:65:0D
NVIDIA=00:04:4B
Espressif ESP32=24:0A:C4,30:AE:A4,A4:CF:12,CC:50:E3,7C:9E:BD,40:22:D8,18:FE:34,5C:CF:7F,EC:FA:BC,84:CC:A8,C8:C9:A3,08:3A:F2,B4:E6:2D
Tuya Smart=D8:F1:5B,10:D5:61,70:89:76,50:8A:06
Shelly Smart=E8:DB:84,C4:5B:BE
Roborock=B0:4A:39
Epson=00:00:48
Canon=00:1E:8F
Brother=30:05:5C
"@
    $OuiVendors = @{}
    foreach ($ln in ($OuiGroups -split "`r?`n")) {
        if ($ln -match '^([^=]+)=(.+)$') {
            $brand = $matches[1].Trim()
            foreach ($pref in ($matches[2] -split ',')) { $OuiVendors[$pref.Trim().ToUpper()] = $brand }
        }
    }

    $OnlineOuiCache = @{}
    $script:LastApi = [DateTime]::MinValue
    $SpeedProfiles = @{
        "slow"   = @{ waveSize = 12; pingMs = 460; waveWaitMs = 600; wavePauseMs = 240; label = "Wolny" }
        "normal" = @{ waveSize = 24; pingMs = 340; waveWaitMs = 440; wavePauseMs = 100; label = "Normalny" }
        "fast"   = @{ waveSize = 48; pingMs = 240; waveWaitMs = 320; wavePauseMs = 30;  label = "Szybki" }
        "turbo"  = @{ waveSize = 86; pingMs = 170; waveWaitMs = 230; wavePauseMs = 0;   label = "Turbo" }
    }

    function Add-Probe($proto, $target, $info, $latency) {
        [Threading.Monitor]::Enter($S.Lock)
        try {
            $S.ProbeSeq++
            [void]$S.Probes.Add([ordered]@{ seq = $S.ProbeSeq; time = (Get-Date -Format "HH:mm:ss"); proto = $proto; target = $target; info = $info; latency = $latency })
            while ($S.Probes.Count -gt 120) { $S.Probes.RemoveAt(0) }
        } finally { [Threading.Monitor]::Exit($S.Lock) }
    }

    function Get-NetInfo {
        $localIp = "127.0.0.1"
        try { $u = [Net.Sockets.UdpClient]::new(); $u.Connect("8.8.8.8", 80); $localIp = $u.Client.LocalEndPoint.Address.ToString(); $u.Close() } catch {}
        $gw = $null; $localMac = "LOCAL"
        foreach ($ni in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($ni.OperationalStatus -ne "Up") { continue }
            $props = $ni.GetIPProperties()
            if ($props.UnicastAddresses | Where-Object { $_.Address.ToString() -eq $localIp }) {
                try { $ph = $ni.GetPhysicalAddress().ToString(); if ($ph.Length -eq 12) { $localMac = ($ph -replace '(.{2})(?=.)', '$1:').ToUpper() } } catch {}
                foreach ($g in $props.GatewayAddresses) {
                    if ($g.Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $g.Address.ToString() -ne "0.0.0.0") { $gw = $g.Address.ToString(); break }
                }
                if ($gw) { break }
            }
        }
        $p = $localIp.Split(".")
        $pref = if ($p.Length -eq 4) { "$($p[0]).$($p[1]).$($p[2])" } else { "192.168.1" }
        if (-not $gw) { $gw = "$pref.1" }
        return @{ local_ip = $localIp; local_mac = $localMac; gateway = $gw; prefix = $pref; subnet = "$pref.0/24" }
    }

    function Get-LiveNeighbors {
        $all = @{}; $reach = @{}
        try {
            foreach ($n in (Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop)) {
                $ip = $n.IPAddress; $mac = $n.LinkLayerAddress
                if (-not $ip -or -not $mac) { continue }
                $m = $mac.Replace("-", ":").ToUpper()
                if ($m -in @("00:00:00:00:00:00","FF:FF:FF:FF:FF:FF") -or $n.State -in @("Permanent","Unreachable","Incomplete")) { continue }
                if ([int]($ip.Split(".")[0]) -ge 224 -or $ip.EndsWith(".255") -or $ip.StartsWith("169.254.") -or $ip.StartsWith("127.")) { continue }
                $all[$ip] = $m
                if ($n.State -in @("Reachable","Delay","Probe")) { $reach[$ip] = $m }
            }
        } catch {
            foreach ($line in (& arp -a 2>$null)) {
                if ($line -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([0-9a-fA-F]{2}(?:-[0-9a-fA-F]{2}){5})\s+(\S+)') {
                    $ip = $matches[1]; $m = $matches[2].Replace("-", ":").ToUpper()
                    if ($m -eq "FF:FF:FF:FF:FF:FF" -or $matches[3] -match "stat") { continue }
                    if ([int]($ip.Split(".")[0]) -ge 224 -or $ip.EndsWith(".255") -or $ip.StartsWith("169.254.")) { continue }
                    $all[$ip] = $m
                }
            }
        }
        return @{ all = $all; reachable = $reach }
    }

    function Get-VendorInfo($mac) {
        if (-not $mac -or $mac.Length -lt 8 -or $mac -eq "LOCAL") { return @{ vendor = "Nieokreślona"; isPrivate = $false; isHw = $false } }
        $pref = $mac.Substring(0, 8).ToUpper()
        if ($OuiVendors.ContainsKey($pref)) { return @{ vendor = $OuiVendors[$pref]; isPrivate = $false; isHw = $true } }
        try { if (([Convert]::ToInt32($mac.Substring(1, 1), 16) -band 2) -ne 0) { return @{ vendor = "Ukryta (Losowy MAC)"; isPrivate = $true; isHw = $false } } } catch {}

        if (-not $OnlineOuiCache.ContainsKey($pref) -and ([DateTime]::UtcNow - $script:LastApi).TotalMilliseconds -ge 650) {
            $script:LastApi = [DateTime]::UtcNow
            $OnlineOuiCache[$pref] = ""
            try {
                $req = [Net.HttpWebRequest]::Create("https://api.macvendors.com/$pref")
                $req.Timeout = 750; $req.UserAgent = "LANRADAR/5.0"
                $r = $req.GetResponse(); $sr = [IO.StreamReader]::new($r.GetResponseStream(), [Text.Encoding]::UTF8)
                $nm = $sr.ReadToEnd().Trim(); $sr.Close(); $r.Close()
                if ($nm.Length -ge 2 -and $nm -notmatch "errors|Not Found") {
                    $cl = ($nm -replace ',?\s*(Inc\.?|Corp\.?|Corporation|Ltd\.?|Limited|Co\.?,?\s*Ltd\.?|LLC|GmbH|Technologies|Technology|Electronics|Communications)\b.*', '').Trim()
                    if (-not $cl) { $cl = $nm }
                    $cl = $cl.Substring(0, [Math]::Min(24, $cl.Length)).Trim()
                    $OnlineOuiCache[$pref] = $cl; $OuiVendors[$pref] = $cl
                    Add-Probe "OUI" $pref "Marka IEEE: $cl" "API"
                }
            } catch {}
        }
        if ($OnlineOuiCache[$pref]) { return @{ vendor = $OnlineOuiCache[$pref]; isPrivate = $false; isHw = $true } }
        return @{ vendor = "Nieznana ($pref)"; isPrivate = $false; isHw = $false }
    }

    function Get-MdnsDevices {
        $found = @{}; $udp = $null
        try {
            $udp = [Net.Sockets.UdpClient]::new(); $udp.Client.ReceiveTimeout = 110
            foreach ($svc in @("_services._dns-sd._udp.local","_http._tcp.local","_smb._tcp.local","_googlecast._tcp.local","_airplay._tcp.local")) {
                $ms = New-Object IO.MemoryStream
                $ms.Write([byte[]]@(0,0,0,0,0,1,0,0,0,0,0,0), 0, 12)
                foreach ($l in $svc.Split(".")) { $b = [Text.Encoding]::ASCII.GetBytes($l); $ms.WriteByte([byte]$b.Length); $ms.Write($b, 0, $b.Length) }
                $ms.Write([byte[]]@(0,0,12,128,1), 0, 5)
                $pkt = $ms.ToArray(); [void]$udp.Send($pkt, $pkt.Length, "224.0.0.251", 5353)
            }
            $end = [DateTime]::UtcNow.AddMilliseconds(350)
            while ([DateTime]::UtcNow -lt $end) {
                try {
                    $ep = [Net.IPEndPoint]::new([Net.IPAddress]::Any, 0)
                    $resp = $udp.Receive([ref]$ep); $rip = $ep.Address.ToString()
                    if (-not $found.ContainsKey($rip)) { $found[$rip] = @{ host = ""; model = ""; friendly = "" } }
                    $txt = [Text.Encoding]::UTF8.GetString($resp)
                    if (-not $found[$rip].model -and $txt -match '(?:model|md|ty)=([A-Za-z0-9 _\-\.\(\)]{2,36})') { $found[$rip].model = ($matches[1] -replace '[^\x20-\x7E]', '').Trim() }
                    if (-not $found[$rip].friendly -and $txt -match 'fn=([A-Za-z0-9 _\-\.]{2,34})') { $found[$rip].friendly = ($matches[1] -replace '[^\x20-\x7E]', '').Trim() }
                    if (-not $found[$rip].host) {
                        foreach ($m in [regex]::Matches($txt, '([A-Za-z][A-Za-z0-9\-_]{2,26})[^\x20-\x7E]+local')) {
                            $c = $m.Groups[1].Value
                            if ($c -notmatch '^(_|tcp|udp|dns-sd|services|http|smb|airplay|googlecast|device-info|companion-link|workstation)') { $found[$rip].host = $c; break }
                        }
                    }
                } catch { break }
            }
        } catch {} finally { if ($udp) { try { $udp.Close(); $udp.Dispose() } catch {} } }
        return $found
    }

    function Get-NetBiosName($ip) {
        $udp = $null
        try {
            $udp = [Net.Sockets.UdpClient]::new(); $udp.Client.ReceiveTimeout = 140; $udp.Client.SendTimeout = 140
            $pkt = [byte[]]@(0xA1,0xB2,0,0,0,1,0,0,0,0,0,0,0x20,0x43,0x4B,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,65,0,0,0x21,0,1)
            [void]$udp.Send($pkt, $pkt.Length, $ip, 137)
            $ep = [Net.IPEndPoint]::new([Net.IPAddress]::Any, 0)
            $resp = $udp.Receive([ref]$ep)
            if ($resp.Length -gt 57) {
                for ($i = 0; $i -lt $resp[56]; $i++) {
                    $off = 57 + ($i * 18); if ($off + 18 -gt $resp.Length) { break }
                    if ($resp[$off + 15] -eq 0 -and (([int]$resp[$off + 16] -band 0x80) -eq 0)) {
                        $cl = ([Text.Encoding]::ASCII.GetString($resp, $off, 15) -replace '[^\x20-\x7E]', '').Trim()
                        if ($cl.Length -gt 1) { return $cl }
                    }
                }
            }
        } catch {} finally { if ($udp) { try { $udp.Close(); $udp.Dispose() } catch {} } }
        return ""
    }

    function Get-SsdpDevices {
        $found = @{}; $udp = $null
        try {
            $udp = [Net.Sockets.UdpClient]::new(); $udp.Client.ReceiveTimeout = 130
            $b = [Text.Encoding]::ASCII.GetBytes("M-SEARCH * HTTP/1.1`r`nHOST: 239.255.255.250:1900`r`nMAN: `"ssdp:discover`"`r`nMX: 1`r`nST: ssdp:all`r`n`r`n")
            [void]$udp.Send($b, $b.Length, "239.255.255.250", 1900)
            $end = [DateTime]::UtcNow.AddMilliseconds(320)
            while ([DateTime]::UtcNow -lt $end) {
                try {
                    $ep = [Net.IPEndPoint]::new([Net.IPAddress]::Any, 0)
                    $resp = $udp.Receive([ref]$ep); $rip = $ep.Address.ToString()
                    if ($found.ContainsKey($rip)) { continue }
                    $txt = [Text.Encoding]::UTF8.GetString($resp)
                    $loc = if ($txt -match '(?im)^LOCATION:\s*(http://[^\r\n]+)') { $matches[1].Trim() } else { "" }
                    $found[$rip] = @{ location = $loc; friendly = ""; maker = ""; model = "" }
                } catch { break }
            }
        } catch {} finally { if ($udp) { try { $udp.Close(); $udp.Dispose() } catch {} } }

        foreach ($rip in @($found.Keys)) {
            if (-not $found[$rip].location) { continue }
            try {
                $req = [Net.HttpWebRequest]::Create($found[$rip].location); $req.Timeout = 220
                $r = $req.GetResponse(); $sr = [IO.StreamReader]::new($r.GetResponseStream(), [Text.Encoding]::UTF8)
                $xml = $sr.ReadToEnd(); $sr.Close(); $r.Close()
                if ($xml -match '(?is)<friendlyName>\s*([^<]{2,40}?)\s*</friendlyName>') { $found[$rip].friendly = $matches[1].Trim() }
                if ($xml -match '(?is)<manufacturer>\s*([^<]{2,34}?)\s*</manufacturer>') { $found[$rip].maker = $matches[1].Trim() }
                if ($xml -match '(?is)<modelName>\s*([^<]{2,34}?)\s*</modelName>') { $found[$rip].model = $matches[1].Trim() }
            } catch {}
        }
        return $found
    }

    function Build-Identity($ip, $isLocal, $isGw, $dnsName, $nbName, $mdns, $ssdp, $vInfo, $isTrueNas) {
        $oct = $ip.Split(".")[-1]
        $brand = $vInfo.vendor; $isHw = $vInfo.isHw; $model = ""

        # ODRZUC falszywe modele Samby (MacPro7,1 / Xserve / RackMac) na serwerach Dell/Linux/TrueNAS!
        $rawModel = if ($mdns -and $mdns.model) { $mdns.model } else { "" }
        $isSambaSpoof = ($rawModel -match '^(MacPro|Xserve|RackMac|TimeCapsule)') -and ($isTrueNas -or ($isHw -and $brand -ne "Apple"))
        if ($rawModel -and -not $isSambaSpoof) { $model = $rawModel }
        elseif ($ssdp -and $ssdp.model) { $model = $ssdp.model }

        # Prawdziwa marka z MAC ma absolutny priorytet - nigdy jej nie nadpisuj!
        if (-not $isHw) {
            if ($ssdp -and $ssdp.maker) { $brand = $ssdp.maker }
            elseif ($model -match '^(iPhone|iPad|MacBook|AppleTV|iMac)') { $brand = "Apple" }
            elseif ($model -match 'Galaxy|SM-|Samsung') { $brand = "Samsung" }
            elseif ($model -match 'Chromecast|Google|Nest|Pixel') { $brand = "Google" }
            elseif ($model -match 'PlayStation|PS5|PS4') { $brand = "Sony PlayStation" }
        }

        if ($isLocal) { return @{ name = $env:COMPUTERNAME; brand = if ($isHw) { "$brand (Ten PC)" } else { "Ten komputer" }; model = ""; isKnown = $true } }
        if ($isTrueNas) {
            $th = if ($dnsName -and $dnsName -ne $ip) { $dnsName.Split(".")[0] } elseif ($mdns -and $mdns.host) { $mdns.host } elseif ($nbName) { $nbName } else { "" }
            $tn = if ($th -and $th -match 'truenas') { $th } elseif ($th) { "TrueNAS ($th)" } else { "TrueNAS Server" }
            return @{ name = $tn; brand = if ($isHw) { $brand } else { "Serwer NAS" }; model = "TrueNAS SCALE"; isKnown = $true }
        }
        if ($ssdp -and $ssdp.friendly) { return @{ name = $ssdp.friendly; brand = $brand; model = $model; isKnown = $true } }
        if ($mdns -and $mdns.friendly) { return @{ name = $mdns.friendly; brand = $brand; model = $model; isKnown = $true } }
        if ($nbName) { return @{ name = $nbName; brand = $brand; model = $model; isKnown = $true } }
        if ($mdns -and $mdns.host) { return @{ name = $mdns.host; brand = $brand; model = $model; isKnown = $true } }
        if ($dnsName -and $dnsName -ne $ip) {
            $sd = $dnsName.Split(".")[0]
            if ($sd -notmatch '^\d+$' -and $sd -notmatch '^host-?\d+$') { return @{ name = $sd; brand = $brand; model = $model; isKnown = $true } }
        }
        if ($isGw) { return @{ name = if ($isHw) { "Router $brand" } else { "Router / Brama" }; brand = $brand; model = $model; isKnown = $true } }
        if ($model) { return @{ name = $model; brand = $brand; model = $model; isKnown = $true } }
        if ($isHw) { return @{ name = "$brand (.$oct)"; brand = $brand; model = ""; isKnown = $true } }
        if ($vInfo.isPrivate) { return @{ name = "Prywatny MAC (.$oct)"; brand = $brand; model = ""; isKnown = $false } }
        return @{ name = "Nieznane (.$oct)"; brand = $brand; model = ""; isKnown = $false }
    }

    function Guess-Type($isLocal, $isGw, $isTrueNas, $name, $brand, $model, $isPriv, $svcCnt) {
        if ($isGw) { return "router" }
        if ($isTrueNas) { return "truenas" }
        if ($isLocal) { return "pc" }
        $t = "$name $brand $model".ToLower()
        if ($svcCnt -gt 0 -or $t -match "proxmox|truenas|synology|qnap|qemu|vmware|virtualbox|hyper-v|raspberry|supermicro|serwer|nas|homelab|ubuntu|debian|docker") { return "server" }
        if ($t -match "playstation|ps5|ps4|xbox|nintendo") { return "console" }
        if ($t -match "smart tv|bravia|webos|tizen|philips|lg elec|hisense|tcl|chromecast|apple tv|sonos") { return "tv" }
        if ($t -match "epson|canon|brother|drukarka|printer|bambu|creality|prusa") { return "printer" }
        if ($t -match "espressif|esp32|esp8266|tuya|shelly|roborock|hue|aqara|tapo|tp-link|ubiquiti|mikrotik|mercusys|halny") { return "iot" }
        if ($isPriv -or $t -match "iphone|ipad|galaxy|samsung|xiaomi|redmi|poco|pixel|oneplus|oppo|motorola|huawei|smartfon|telefon|android") { return "mobile" }
        if ($t -match "macbook|laptop|notebook|thinkpad|ideapad|xps|latitude|g15") { return "laptop" }
        if ($t -match "dell|lenovo|hp|asus|acer|msi|gigabyte|asrock|intel|realtek|desktop|pc|windows|apple") { return "pc" }
        return "device"
    }

    function Upsert-LiveDevice($ip, $ms, $mac, $isLocal, $isGw, $ssdpMap, $mdnsMap) {
        $ex = $null
        [Threading.Monitor]::Enter($S.Lock)
        try { if ($S.Devices.ContainsKey($ip)) { $ex = $S.Devices[$ip] } } finally { [Threading.Monitor]::Exit($S.Lock) }

        if (-not $mac -or $mac -eq "-") { $mac = if ($ex -and $ex.mac -ne "-") { $ex.mac } else { "-" } }
        $vInfo = Get-VendorInfo $mac
        $dns = if ($ex) { $ex._dns } else { "" }
        $nb  = if ($ex) { $ex._nb } else { "" }
        $ssdp = if ($ssdpMap -and $ssdpMap.ContainsKey($ip)) { $ssdpMap[$ip] } elseif ($ex) { $ex._ssdp } else { $null }
        $mdns = if ($mdnsMap -and $mdnsMap.ContainsKey($ip)) { $mdnsMap[$ip] } elseif ($ex) { $ex._mdns } else { $null }

        if (-not $isLocal) {
            if (-not $dns) {
                try {
                    $dt = [Net.Dns]::GetHostEntryAsync($ip)
                    if ($dt.Wait(190) -and $dt.Status -eq "RanToCompletion") {
                        $dns = $dt.Result.HostName
                        if ($dns -and $dns -ne $ip) { Add-Probe "DNS" $ip "Host: $($dns.Split('.')[0])" "PTR" }
                    }
                } catch {}
            }
            if (-not $nb) {
                $nb = Get-NetBiosName $ip
                if ($nb) { Add-Probe "NBNS" $ip "PC/SMB: $nb" "UDP" }
            }
        }

        $hint = "$dns $nb $($mdns.host) $($ssdp.friendly)"
        $svcs = if ($ex -and $ex._svcDone) { @($ex.services) } else { @() }
        $isTn = if ($ex) { [bool]$ex.is_truenas } else { $false }
        if ((-not $ex -or -not $ex._svcDone) -and -not $isLocal -and -not $isGw) {
            $res = Scan-HostServices $ip $hint $false
            $isTn = $res.isTrueNas
            $svcs = @($res.services)
            foreach ($sv in $svcs) { Add-Probe "APP" $ip "Usługa: $($sv.name)" $(if ($isTn) { "TrueNAS" } else { "SRV" }) }
        }

        $id = Build-Identity $ip $isLocal $isGw $dns $nb $mdns $ssdp $vInfo $isTn
        $tp = Guess-Type $isLocal $isGw $isTn $id.name $id.brand $id.model $vInfo.isPrivate $svcs.Count
        $lat = if ($isLocal) { 0 } elseif ($null -ne $ms) { $ms } elseif ($ex) { $ex.latency } else { $null }
        $isNew = ($null -eq $ex)

        $obj = [ordered]@{
            ip=$ip; mac=$mac; vendor=$id.brand; model=$id.model; hostname=$id.name; latency=$lat; type=$tp
            is_local=$isLocal; is_gateway=$isGw; is_truenas=$isTn; is_private=$vInfo.isPrivate; is_known=$id.isKnown
            services=@($svcs); last_seen=(Get-Date -Format "HH:mm:ss"); missed=0
            _dns=$dns; _nb=$nb; _ssdp=$ssdp; _mdns=$mdns; _svcDone=$true
        }
        [Threading.Monitor]::Enter($S.Lock)
        try { $S.Devices[$ip] = $obj } finally { [Threading.Monitor]::Exit($S.Lock) }
        if ($isNew -and -not $isLocal) { Add-Probe "ARP" $ip "$($id.name) • $($id.brand)" $(if ($null -ne $lat) { "$lat ms" } else { "LIVE" }) }
    }

    while (-not $S.Stop) {
        if (-not $S.ScanRequested) { Start-Sleep -Milliseconds 120; continue }
        $S.ScanRequested = $false; $S.Scanning = $true; $S.Progress = 3; $S.Stage = "Wykrywanie sieci..."
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            $net = Get-NetInfo
            $S.LocalIp = $net.local_ip; $S.Gateway = $net.gateway; $S.Subnet = $net.subnet; $pref = $net.prefix
            $seen = New-Object Collections.Generic.HashSet[string]
            $prof = $SpeedProfiles[$S.SpeedMode]; if (-not $prof) { $prof = $SpeedProfiles["normal"] }
            Add-Probe "SYS" $net.subnet "Start skanu [$($prof.label)]" "LIVE"

            # Faza 1: Ten komputer + brama
            $nbr0 = Get-LiveNeighbors
            [void]$seen.Add($net.local_ip)
            Upsert-LiveDevice $net.local_ip 0 $net.local_mac $true $false @{} @{}

            $gwPing = [Net.NetworkInformation.Ping]::new(); $gwMs = $null
            try { $gr = $gwPing.Send($net.gateway, 400); if ($gr.Status -eq "Success") { $gwMs = [Math]::Max(1, [int]$gr.RoundtripTime) } }
            catch {} finally { $gwPing.Dispose() }
            [void]$seen.Add($net.gateway)
            Upsert-LiveDevice $net.gateway $gwMs $nbr0.all[$net.gateway] $false $true @{} @{}
            $S.Progress = 10

            # Faza 2: mDNS + UPnP/SSDP
            $S.Stage = "Nasłuch mDNS & UPnP..."
            $mdnsMap = Get-MdnsDevices
            foreach ($mip in $mdnsMap.Keys) {
                if ($mip.StartsWith("$pref.") -and $mdnsMap[$mip].host) { Add-Probe "MDNS" $mip "Host: $($mdnsMap[$mip].host).local" "UDP" }
            }
            $ssdpMap = Get-SsdpDevices
            foreach ($sip in $ssdpMap.Keys) {
                if ($sip.StartsWith("$pref.")) {
                    $lbl = if ($ssdpMap[$sip].friendly) { $ssdpMap[$sip].friendly } else { $ssdpMap[$sip].model }
                    if ($lbl) { Add-Probe "SSDP" $sip "UPnP: $($lbl.Substring(0, [Math]::Min(32, $lbl.Length)))" "LIVE" }
                }
            }
            $S.Progress = 18

            # Faza 3: Fale skanowania z natychmiastowa reakcja na zmiane predkosci
            $start = 1
            while ($start -le 254 -and -not $S.Stop) {
                $prof = $SpeedProfiles[$S.SpeedMode]; if (-not $prof) { $prof = $SpeedProfiles["normal"] }
                $end = [Math]::Min(254, $start + $prof.waveSize - 1)
                $S.Stage = "Skan .$start-.$end ($($prof.label))"

                $jobs = New-Object Collections.ArrayList; $tasks = New-Object Collections.ArrayList
                for ($i = $start; $i -le $end; $i++) {
                    $ip = "$pref.$i"
                    $p = [Net.NetworkInformation.Ping]::new()
                    $t = $p.SendPingAsync($ip, $prof.pingMs)
                    [void]$jobs.Add(@{ ip = $ip; pinger = $p; task = $t }); [void]$tasks.Add($t)
                }
                try {
                    $arr = [Threading.Tasks.Task[]]$tasks.ToArray([Threading.Tasks.Task])
                    [void][Threading.Tasks.Task]::WhenAll($arr).Wait($prof.waveWaitMs)
                } catch {}

                $nbrNow = Get-LiveNeighbors
                $waveLive = New-Object Collections.ArrayList
                foreach ($j in $jobs) {
                    $ip = $j.ip; $ok = $false; $ms = $null
                    try {
                        if ($j.task.Status -eq "RanToCompletion" -and $j.task.Result.Status -eq "Success") {
                            $ok = $true; $ms = [Math]::Max(1, [int]$j.task.Result.RoundtripTime)
                        }
                    } catch {} finally { try { $j.pinger.Dispose() } catch {} }

                    if ($ok) {
                        Add-Probe "ICMP" $ip "Echo Reply (Online)" "$ms ms"
                        [void]$waveLive.Add(@{ ip = $ip; ms = $ms; mac = $nbrNow.all[$ip] })
                    } elseif ($nbrNow.reachable.ContainsKey($ip) -and $ip -ne $net.local_ip -and $ip -ne $net.gateway) {
                        [void]$waveLive.Add(@{ ip = $ip; ms = $null; mac = $nbrNow.reachable[$ip] })
                    } elseif (($ssdpMap.ContainsKey($ip) -or $mdnsMap.ContainsKey($ip)) -and $ip -ne $net.local_ip -and $ip -ne $net.gateway) {
                        [void]$waveLive.Add(@{ ip = $ip; ms = $null; mac = $nbrNow.all[$ip] })
                    }
                }

                foreach ($item in $waveLive) {
                    $fip = $item.ip
                    [void]$seen.Add($fip)
                    Upsert-LiveDevice $fip $item.ms $item.mac ($fip -eq $net.local_ip) ($fip -eq $net.gateway) $ssdpMap $mdnsMap
                }

                $S.Progress = [Math]::Min(97, 18 + [int](($end / 254.0) * 79))
                $start = $end + 1
                if ($prof.wavePauseMs -gt 0 -and $start -le 254) { Start-Sleep -Milliseconds $prof.wavePauseMs }
            }

            # Faza 4: Usuwanie rozlaczonych urzadzen
            $remList = New-Object Collections.ArrayList
            [Threading.Monitor]::Enter($S.Lock)
            try {
                foreach ($kip in @($S.Devices.Keys)) {
                    if ($kip -eq $net.local_ip -or $kip -eq $net.gateway) { continue }
                    if (-not $seen.Contains($kip)) {
                        $S.Devices[$kip].missed++
                        if ($S.Devices[$kip].missed -ge 2) {
                            [void]$remList.Add(@{ ip = $kip; name = $S.Devices[$kip].hostname })
                            $S.Devices.Remove($kip)
                        }
                    }
                }
            } finally { [Threading.Monitor]::Exit($S.Lock) }
            foreach ($rm in $remList) { Add-Probe "SYS" $rm.ip "Rozłączono: $($rm.name)" "OFFLINE" }

            $sw.Stop(); $S.ScanCount++; $S.LastDuration = [Math]::Round($sw.Elapsed.TotalSeconds, 2)
            $S.Progress = 100; $S.Stage = "LIVE ($($S.LastDuration)s)"
            Add-Probe "SYS" $net.subnet "Cykl #$($S.ScanCount) zakończony ($($S.LastDuration)s)" "DONE"
        } catch { $S.Stage = "Błąd skanu" } finally { $S.Scanning = $false }
    }
}

$Runspace = [runspacefactory]::CreateRunspace(); $Runspace.Open()
$BgPs = [powershell]::Create(); $BgPs.Runspace = $Runspace
[void]$BgPs.AddScript($ScannerScript).AddArgument($Shared).AddArgument($WebProbeModule)
$BgHandle = $BgPs.BeginInvoke()

function Get-StateSnapshot {
    [Threading.Monitor]::Enter($Shared.Lock)
    try {
        $devs = @($Shared.Devices.Values | Sort-Object { [int]($_.ip.Split(".")[3]) } | ForEach-Object {
            [ordered]@{
                ip=$_.ip; mac=$_.mac; vendor=$_.vendor; model=$_.model; hostname=$_.hostname; latency=$_.latency
                type=$_.type; is_local=$_.is_local; is_gateway=$_.is_gateway; is_truenas=$_.is_truenas
                is_private=$_.is_private; is_known=$_.is_known; services=@($_.services); last_seen=$_.last_seen
            }
        })
        return [ordered]@{
            scanning=$Shared.Scanning; speed=$Shared.SpeedMode; progress=$Shared.Progress; stage=$Shared.Stage
            local_ip=$Shared.LocalIp; gateway=$Shared.Gateway; subnet=$Shared.Subnet
            scan_count=$Shared.ScanCount; last_duration=$Shared.LastDuration; devices=@($devs); probes=@($Shared.Probes)
        }
    } finally { [Threading.Monitor]::Exit($Shared.Lock) }
}

function Invoke-ManualPing($ip) {
    $ping = [Net.NetworkInformation.Ping]::new()
    try {
        $r = $ping.Send($ip, 900)
        if ($r.Status -eq "Success") {
            $ms = [Math]::Max(1, [int]$r.RoundtripTime)
            return @{ ip=$ip; alive=$true; latency=$ms; probe=@{ time=(Get-Date -Format "HH:mm:ss"); proto="ICMP"; target=$ip; info="Manual Ping OK"; latency="$ms ms" } }
        }
    } catch {} finally { $ping.Dispose() }
    return @{ ip=$ip; alive=$false; latency=$null; probe=@{ time=(Get-Date -Format "HH:mm:ss"); proto="ICMP"; target=$ip; info="Request Timed Out"; latency="TIMEOUT" } }
}

function Invoke-ManualApps($ip) {
    $res = Scan-HostServices $ip "" $true
    $svcs = @($res.services)
    $now = Get-Date -Format "HH:mm:ss"
    $probes = @($svcs | ForEach-Object { @{ time=$now; proto="APP"; target=$ip; info="Usługa: $($_.name)"; latency="LIVE" } })
    [Threading.Monitor]::Enter($Shared.Lock)
    try {
        if ($Shared.Devices.ContainsKey($ip)) {
            $Shared.Devices[$ip].services = $svcs
            if ($res.isTrueNas) {
                $Shared.Devices[$ip].is_truenas = $true; $Shared.Devices[$ip].type = "truenas"
                $Shared.Devices[$ip].model = "TrueNAS SCALE"; $Shared.Devices[$ip].is_known = $true
            }
        }
    } finally { [Threading.Monitor]::Exit($Shared.Lock) }
    return [ordered]@{ ip=$ip; services=$svcs; is_truenas=$res.isTrueNas; probes=$probes }
}

function Send-Http($stream, $code, $ctype, [byte[]]$body) {
    $rsn = switch ($code) { 200 { "OK" } 400 { "Bad Request" } default { "Not Found" } }
    $hdr = "HTTP/1.1 $code $rsn`r`nContent-Type: $ctype`r`nCache-Control: no-store`r`nAccess-Control-Allow-Origin: *`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($hdr); $stream.Write($hb, 0, $hb.Length)
    if ($body.Length -gt 0) { $stream.Write($body, 0, $body.Length) }
    $stream.Flush()
}

function Send-Json($stream, $obj, $code = 200) {
    $json = $obj | ConvertTo-Json -Depth 6 -Compress
    Send-Http $stream $code "application/json; charset=utf-8" ([Text.Encoding]::UTF8.GetBytes($json))
}

$Port = 8080; $listener = $null
for ($pTry = 8080; $pTry -le 8095; $pTry++) {
    try { $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $pTry); $l.Start(); $listener = $l; $Port = $pTry; break } catch {}
}
if (-not $listener) { Write-Host "[ERROR] Brak wolnych portow (8080-8095)." -ForegroundColor Red; exit 1 }

$url = "http://127.0.0.1:$Port"
Write-Host "[LANRADAR v5 FINAL] Panel uruchomiony: $url" -ForegroundColor Cyan
Write-Host "[LANRADAR v5 FINAL] Priorytet marek MAC + sledzenie 301/302 TrueNAS. Zamknij okno, aby wylaczyc." -ForegroundColor DarkGray
Start-Process $url

try {
    while ($true) {
        $client = $listener.AcceptTcpClient(); $client.ReceiveTimeout = 2000
        try {
            $stream = $client.GetStream(); $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::ASCII)
            $reqLine = $reader.ReadLine(); if ([string]::IsNullOrWhiteSpace($reqLine)) { continue }
            while ($true) { $h = $reader.ReadLine(); if ([string]::IsNullOrEmpty($h)) { break } }

            $parts = $reqLine.Split(" ")
            $rawTarget = if ($parts.Length -ge 2) { $parts[1] } else { "/" }
            $path = $rawTarget.Split("?")[0]
            $query = if ($rawTarget.Contains("?")) { $rawTarget.Substring($rawTarget.IndexOf("?") + 1) } else { "" }
            $ipParam = if ($query -match '(?:^|&)ip=([^&]+)') { [Uri]::UnescapeDataString($matches[1]).Trim() } else { "" }
            $modeParam = if ($query -match '(?:^|&)mode=([^&]+)') { [Uri]::UnescapeDataString($matches[1]).Trim().ToLower() } else { "" }

            if ($path -eq "/" -or $path -eq "/index.html") { Send-Http $stream 200 "text/html; charset=utf-8" $HtmlBytes }
            elseif ($path -eq "/api/state") { Send-Json $stream (Get-StateSnapshot) }
            elseif ($path -eq "/api/scan/start") { if (-not $Shared.Scanning) { $Shared.ScanRequested = $true }; Send-Json $stream @{ ok = $true } }
            elseif ($path -eq "/api/speed") {
                if ($modeParam -in @("slow","normal","fast","turbo")) { $Shared.SpeedMode = $modeParam; Send-Json $stream @{ ok = $true; speed = $modeParam } }
                else { Send-Json $stream @{ error = "Nieznany tryb" } 400 }
            }
            elseif ($path -eq "/api/ping") {
                [Net.IPAddress]$parsed = $null
                if (-not [Net.IPAddress]::TryParse($ipParam, [ref]$parsed)) { Send-Json $stream @{ error = "Niepoprawne IP" } 400 }
                else { Send-Json $stream (Invoke-ManualPing $ipParam) }
            }
            elseif ($path -eq "/api/apps") {
                [Net.IPAddress]$parsed = $null
                if (-not [Net.IPAddress]::TryParse($ipParam, [ref]$parsed)) { Send-Json $stream @{ error = "Niepoprawne IP" } 400 }
                else { Send-Json $stream (Invoke-ManualApps $ipParam) }
            }
            else { Send-Http $stream 404 "text/plain" ([byte[]]@()) }
        } catch {} finally { try { $client.Close() } catch {} }
    }
} finally {
    $Shared.Stop = $true; $listener.Stop()
    try { $BgPs.Dispose(); $Runspace.Close() } catch {}
}
###LANRADAR_BLOCK###
<!DOCTYPE html>
<html lang="pl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>LANRADAR v5 FINAL // Live Network & TrueNAS</title>
  <style>
    :root {
      --bg: #04070f; --panel: #0a101d; --border: #18253d; --text: #e6f1ff; --muted: #6c83a6;
      --cyan: #22d3ee; --truenas: #00b4ff; --green: #10b981; --amber: #f59e0b;
      --pink: #f472b6; --purple: #a78bfa; --orange: #fb923c; --red: #ef4444;
    }
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      background: var(--bg); color: var(--text); font-family: 'Segoe UI', system-ui, sans-serif;
      height: 100vh; display: flex; flex-direction: column; overflow: hidden; user-select: none;
    }
    header {
      height: 58px; background: rgba(10,16,29,0.96); border-bottom: 1px solid var(--border);
      display: flex; align-items: center; justify-content: space-between; padding: 0 16px; gap: 10px; flex-shrink: 0; z-index: 10;
    }
    .brand { display: flex; align-items: center; gap: 9px; font-weight: 800; letter-spacing: 1.3px; font-size: 13.5px; }
    .brand .dot {
      width: 10px; height: 10px; border-radius: 50%; background: var(--cyan);
      box-shadow: 0 0 14px var(--cyan), 0 0 28px var(--cyan); animation: pulseDot 2.4s ease-in-out infinite;
    }
    @keyframes pulseDot { 0%,100% { transform: scale(1); opacity: 1; } 50% { transform: scale(1.45); opacity: 0.45; } }
    .controls { display: flex; align-items: center; gap: 7px; font-family: Consolas, monospace; font-size: 11.5px; flex-wrap: wrap; }
    .pill { padding: 5px 10px; border-radius: 999px; border: 1px solid var(--border); background: rgba(255,255,255,0.03); color: var(--muted); }
    .speed-group { display: flex; align-items: center; gap: 2px; background: rgba(255,255,255,0.03); border: 1px solid var(--border); padding: 3px; border-radius: 9px; }
    .speed-label { color: var(--muted); font-size: 10px; padding: 0 5px 0 7px; }
    .spd-btn { background: transparent; border: none; color: var(--muted); padding: 4px 8px; border-radius: 6px; font-family: Consolas, monospace; font-size: 11px; cursor: pointer; transition: all 0.25s ease; }
    .spd-btn:hover { color: var(--text); background: rgba(255,255,255,0.05); }
    .spd-btn.active { background: rgba(34,211,238,0.18); color: var(--cyan); box-shadow: inset 0 0 0 1px rgba(34,211,238,0.45), 0 0 12px rgba(34,211,238,0.2); }
    .btn {
      background: linear-gradient(135deg, #06b6d4, #2563eb); color: #fff; border: none;
      padding: 7px 13px; border-radius: 8px; font-weight: 600; font-size: 12px; cursor: pointer;
      transition: transform 0.2s, box-shadow 0.25s, opacity 0.2s; box-shadow: 0 0 14px rgba(6,182,212,0.3);
    }
    .btn:hover { transform: translateY(-1px); box-shadow: 0 0 22px rgba(6,182,212,0.58); }
    .btn:disabled { opacity: 0.55; cursor: wait; transform: none; }
    .btn-ghost { background: rgba(255,255,255,0.025); border: 1px solid var(--border); color: var(--text); box-shadow: none; }
    .btn-ghost:hover { border-color: var(--cyan); color: var(--cyan); box-shadow: 0 0 12px rgba(34,211,238,0.18); }
    .btn-ghost.active { border-color: var(--green); color: var(--green); background: rgba(16,185,129,0.12); }
    .btn-danger { background: rgba(239,68,68,0.1); border: 1px solid rgba(239,68,68,0.35); color: #fca5a5; box-shadow: none; }
    .btn-danger:hover { background: rgba(239,68,68,0.22); border-color: var(--red); color: #fff; box-shadow: none; }

    main { flex: 1; display: grid; grid-template-columns: 1.72fr 1fr; min-height: 0; }
    .map-zone { position: relative; border-right: 1px solid var(--border); background: radial-gradient(circle at center, #0c1b33 0%, #060b16 62%, #03060d 100%); overflow: hidden; }
    canvas#radar { width: 100%; height: 100%; display: block; }
    .map-hud { position: absolute; top: 14px; left: 14px; right: 14px; display: flex; justify-content: space-between; align-items: flex-start; pointer-events: none; font-family: Consolas, monospace; font-size: 11.5px; gap: 10px; }
    .hud-left { display: flex; flex-wrap: wrap; gap: 8px; }
    .hud-box { background: rgba(9,15,28,0.82); border: 1px solid rgba(34,211,238,0.2); padding: 6px 10px; border-radius: 7px; backdrop-filter: blur(8px); }
    .hud-box span { color: var(--cyan); font-weight: 700; }
    .scan-bar-box { width: 225px; background: rgba(9,15,28,0.86); border: 1px solid rgba(34,211,238,0.25); padding: 7px 10px; border-radius: 7px; backdrop-filter: blur(8px); }
    .scan-bar-top { display: flex; justify-content: space-between; margin-bottom: 5px; color: var(--muted); font-size: 10.5px; }
    .scan-bar-top b { color: var(--cyan); }
    .scan-track { height: 5px; background: rgba(255,255,255,0.08); border-radius: 99px; overflow: hidden; }
    .scan-fill { height: 100%; width: 0%; border-radius: 99px; background: linear-gradient(90deg, #06b6d4, #10b981, #38bdf8); box-shadow: 0 0 12px var(--cyan); transition: width 0.45s cubic-bezier(0.22, 1, 0.36, 1); }

    #toastWrap { position: absolute; top: 64px; right: 14px; display: flex; flex-direction: column; gap: 6px; pointer-events: none; z-index: 6; }
    .toast {
      background: rgba(10, 22, 38, 0.92); border: 1px solid var(--green); border-left: 4px solid var(--green); color: #d1fae5;
      padding: 8px 12px; border-radius: 7px; font-family: Consolas, monospace; font-size: 11.5px;
      box-shadow: 0 8px 26px rgba(0,0,0,0.5), 0 0 16px rgba(16,185,129,0.22);
      animation: toastIn 0.5s cubic-bezier(0.22, 1, 0.36, 1), toastOut 0.6s ease 4.2s forwards;
    }
    .toast.off { border-color: var(--red); border-left-color: var(--red); color: #fecaca; }
    @keyframes toastIn { from { opacity: 0; transform: translateX(28px) scale(0.95); } to { opacity: 1; transform: translateX(0) scale(1); } }
    @keyframes toastOut { to { opacity: 0; transform: translateY(-8px) scale(0.96); } }

    .legend { position: absolute; bottom: 14px; right: 14px; display: flex; flex-wrap: wrap; gap: 9px; pointer-events: none; background: rgba(9,15,28,0.78); border: 1px solid var(--border); padding: 6px 11px; border-radius: 8px; font-size: 10.5px; color: var(--muted); backdrop-filter: blur(8px); }
    .leg-item { display: flex; align-items: center; gap: 4px; }
    .leg-dot { width: 7px; height: 7px; border-radius: 50%; }

    #deviceCard {
      position: absolute; bottom: 16px; left: 16px; width: 350px; max-height: 70vh; overflow-y: auto;
      background: rgba(9,15,28,0.96); border: 1px solid var(--cyan); border-radius: 12px; padding: 15px;
      backdrop-filter: blur(12px); box-shadow: 0 14px 40px rgba(0,0,0,0.75), 0 0 24px rgba(34,211,238,0.18);
      display: none; user-select: text; animation: cardPop 0.38s cubic-bezier(0.22, 1, 0.36, 1);
    }
    @keyframes cardPop { from { opacity: 0; transform: translateY(16px) scale(0.95); } to { opacity: 1; transform: translateY(0) scale(1); } }
    #deviceCard h3 { font-size: 15px; display: flex; justify-content: space-between; align-items: center; gap: 8px; }
    .name-edit { display: flex; align-items: center; gap: 6px; min-width: 0; }
    .name-edit span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .edit-btn { background: rgba(34,211,238,0.12); border: 1px solid rgba(34,211,238,0.3); color: var(--cyan); font-size: 10px; padding: 2px 7px; border-radius: 5px; cursor: pointer; }
    .edit-btn:hover { background: rgba(34,211,238,0.25); }
    .close-x { cursor: pointer; color: var(--muted); font-size: 16px; padding: 0 4px; }
    .close-x:hover { color: #fff; }
    .badge-type { display: inline-block; margin-top: 6px; padding: 2px 8px; border-radius: 999px; font-family: Consolas, monospace; font-size: 10.5px; font-weight: 700; background: rgba(34,211,238,0.14); color: var(--cyan); border: 1px solid rgba(34,211,238,0.32); }
    .meta { font-family: Consolas, monospace; font-size: 12px; color: var(--muted); line-height: 1.72; margin: 10px 0 10px; }
    .meta b { color: var(--text); }
    .mac-tip { font-size: 11px; color: #fde68a; background: rgba(245,158,11,0.1); border: 1px solid rgba(245,158,11,0.32); border-radius: 7px; padding: 7px 9px; margin-bottom: 10px; line-height: 1.45; }
    .svc-section { margin: 10px 0 12px; }
    .svc-title { font-size: 11px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.7px; color: var(--cyan); margin-bottom: 7px; }
    .svc-grid { display: flex; flex-wrap: wrap; gap: 6px; }
    .svc-pill { display: inline-flex; align-items: center; gap: 5px; padding: 5px 9px; border-radius: 7px; font-family: Consolas, monospace; font-size: 11.5px; background: rgba(0, 149, 213, 0.16); border: 1px solid rgba(56, 189, 248, 0.45); color: #e0f2fe; text-decoration: none; transition: 0.2s; }
    a.svc-pill:hover { background: rgba(0, 149, 213, 0.34); transform: translateY(-1px); box-shadow: 0 4px 12px rgba(0,149,213,0.3); }
    .svc-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--green); box-shadow: 0 0 6px var(--green); }
    .card-actions { display: flex; gap: 7px; flex-wrap: wrap; }
    .card-actions button { flex: 1; padding: 7px 9px; font-size: 11.5px; white-space: nowrap; }

    .side-zone { display: grid; grid-template-rows: 1.05fr 0.95fr; min-height: 0; background: var(--panel); }
    .panel-box { display: flex; flex-direction: column; min-height: 0; border-bottom: 1px solid var(--border); }
    .panel-header { padding: 9px 14px; font-size: 11.5px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.9px; color: var(--muted); border-bottom: 1px solid var(--border); display: flex; justify-content: space-between; background: rgba(0,0,0,0.26); }
    .sniffer-wrap { flex: 1; overflow-y: auto; font-family: Consolas, monospace; font-size: 11.5px; user-select: text; }
    table { width: 100%; border-collapse: collapse; }
    th { position: sticky; top: 0; background: #080e19; text-align: left; padding: 6px 8px; color: var(--muted); border-bottom: 1px solid var(--border); }
    td { padding: 5px 8px; border-bottom: 1px solid rgba(24,37,61,0.45); white-space: nowrap; }
    tr.row-new { animation: rowFlash 0.9s ease-out; }
    @keyframes rowFlash { from { background: rgba(34,211,238,0.22); } to { background: transparent; } }
    tr:hover td { background: rgba(34,211,238,0.06); }
    .p-ICMP { color: var(--green); font-weight: 700; } .p-ARP { color: var(--amber); font-weight: 700; }
    .p-DNS { color: var(--cyan); font-weight: 700; } .p-MDNS { color: #38bdf8; font-weight: 700; }
    .p-NBNS { color: #7dd3fc; font-weight: 700; } .p-SSDP { color: var(--orange); font-weight: 700; }
    .p-OUI { color: var(--pink); font-weight: 700; } .p-APP { color: #38bdf8; font-weight: 800; }
    .p-SYS { color: var(--purple); font-weight: 700; }

    .term-out { flex: 1; overflow-y: auto; padding: 10px 14px; user-select: text; font-family: Consolas, monospace; font-size: 12px; line-height: 1.55; background: #050810; }
    .term-line { margin-bottom: 3px; word-break: break-word; animation: lineIn 0.28s ease-out; }
    @keyframes lineIn { from { opacity: 0; transform: translateX(-6px); } to { opacity: 1; transform: translateX(0); } }
    .t-ok { color: var(--green); } .t-info { color: var(--cyan); } .t-warn { color: var(--amber); } .t-err { color: var(--red); } .t-muted { color: var(--muted); }
    .term-chips { display: flex; gap: 6px; padding: 6px 12px; background: #070c16; border-top: 1px solid var(--border); flex-wrap: wrap; }
    .chip { font-family: Consolas, monospace; font-size: 11px; padding: 3px 9px; border-radius: 5px; background: #121c2e; border: 1px solid var(--border); color: var(--cyan); cursor: pointer; transition: 0.2s; }
    .chip:hover { border-color: var(--cyan); background: rgba(34,211,238,0.12); }
    .term-input-row { display: flex; align-items: center; padding: 8px 12px; background: #04070d; border-top: 1px solid var(--border); font-family: Consolas, monospace; font-size: 12.5px; }
    .term-input-row span { color: var(--green); margin-right: 8px; }
    .term-input-row input { flex: 1; background: transparent; border: none; color: var(--text); font-family: inherit; font-size: inherit; outline: none; }

    @media (max-width: 1020px) {
      main { grid-template-columns: 1fr; grid-template-rows: 54vh 1fr; }
      .map-zone { border-right: none; border-bottom: 1px solid var(--border); }
      .legend, .speed-label, #subnetPill { display: none; }
    }
  </style>
</head>
<body>
  <header>
    <div class="brand"><div class="dot"></div><span>LANRADAR v5 FINAL</span></div>
    <div class="controls">
      <div id="subnetPill" class="pill">Podsieć: —</div>
      <div class="speed-group">
        <span class="speed-label">PRĘDKOŚĆ:</span>
        <button class="spd-btn" data-speed="slow">Wolny</button>
        <button class="spd-btn active" data-speed="normal">Normalny</button>
        <button class="spd-btn" data-speed="fast">Szybki</button>
        <button class="spd-btn" data-speed="turbo">Turbo</button>
      </div>
      <button id="cleanBtn" class="btn btn-ghost active" title="Ukrywa anonimowe urządzenia bez marki i nazwy">Tylko znane: ON</button>
      <button id="restoreBtn" class="btn btn-ghost" style="display:none;" title="Przywróć ręcznie ukryte urządzenia">Ukryte (0)</button>
      <button id="liveBtn" class="btn btn-ghost active">Auto: ON</button>
      <button id="scanBtn" class="btn">Skanuj</button>
    </div>
  </header>

  <main>
    <section class="map-zone">
      <canvas id="radar"></canvas>
      <div class="map-hud">
        <div class="hud-left">
          <div class="hud-box">WIDOCZNE: <span id="hudCount">0</span></div>
          <div class="hud-box">USŁUGI: <span id="hudApps">0</span></div>
          <div class="hud-box">BRAMA: <span id="hudGw">—</span></div>
        </div>
        <div class="scan-bar-box">
          <div class="scan-bar-top"><span id="hudStage">Inicjalizacja...</span><b id="hudPct">0%</b></div>
          <div class="scan-track"><div id="scanFill" class="scan-fill"></div></div>
        </div>
      </div>

      <div id="toastWrap"></div>

      <div class="legend">
        <div class="leg-item"><div class="leg-dot" style="background:#00b4ff"></div>TrueNAS</div>
        <div class="leg-item"><div class="leg-dot" style="background:#f59e0b"></div>Router</div>
        <div class="leg-item"><div class="leg-dot" style="background:#22d3ee"></div>PC/Laptop</div>
        <div class="leg-item"><div class="leg-dot" style="background:#a78bfa"></div>Serwer</div>
        <div class="leg-item"><div class="leg-dot" style="background:#10b981"></div>Telefon</div>
        <div class="leg-item"><div class="leg-dot" style="background:#fb923c"></div>TV/Konsola</div>
        <div class="leg-item"><div class="leg-dot" style="background:#f472b6"></div>IoT</div>
      </div>

      <div id="deviceCard">
        <h3>
          <div class="name-edit">
            <span id="cName">Host</span>
            <button id="editNameBtn" class="edit-btn">Zmień nazwę</button>
          </div>
          <span class="close-x" id="closeCard">✕</span>
        </h3>
        <div id="cBadge" class="badge-type">URZĄDZENIE</div>
        <div class="meta" id="cMeta"></div>
        <div id="cMacTip" class="mac-tip" style="display:none;">
          To urządzenie ukrywa markę przez losowy adres MAC. Wyłącz „Losowy / Prywatny MAC” dla domowego Wi-Fi w ustawieniach telefonu, a radar sam rozpozna producenta.
        </div>
        <div id="cSvcBox" class="svc-section" style="display:none;">
          <div class="svc-title">Działające usługi / aplikacje</div>
          <div id="cSvcGrid" class="svc-grid"></div>
        </div>
        <div class="card-actions">
          <button id="cPingBtn" class="btn">Ping</button>
          <button id="cAppsBtn" class="btn btn-ghost">Odśwież usługi</button>
          <button id="cHideBtn" class="btn btn-danger">Ukryj</button>
        </div>
      </div>
    </section>

    <section class="side-zone">
      <div class="panel-box">
        <div class="panel-header">
          <span>Live Monitor (TrueNAS Apps / OUI / mDNS / ICMP)</span>
          <span id="probeCount">0 zdarzeń</span>
        </div>
        <div class="sniffer-wrap">
          <table>
            <thead><tr><th>CZAS</th><th>PROTO</th><th>CEL</th><th>INFO</th><th>MS</th></tr></thead>
            <tbody id="snifferBody"></tbody>
          </table>
        </div>
      </div>

      <div class="panel-box" style="border-bottom:none;">
        <div class="panel-header"><span>Terminal sieciowy</span><span>wpisz: help</span></div>
        <div id="termOut" class="term-out"></div>
        <div class="term-chips">
          <button class="chip" data-cmd="scan">scan</button>
          <button class="chip" data-cmd="list">list</button>
          <button class="chip" data-cmd="speed fast">speed fast</button>
          <button class="chip" data-cmd="clear">clear</button>
        </div>
        <form id="termForm" class="term-input-row">
          <span>radar@lan:~$</span>
          <input id="termInput" type="text" autocomplete="off" placeholder="scan / list / apps IP / ping IP / speed slow|normal|fast|turbo" />
        </form>
      </div>
    </section>
  </main>

  <script>
    const asArr = v => Array.isArray(v) ? v : (v ? [v] : []);
    const customNames = JSON.parse(localStorage.getItem("lanradar_names") || "{}");
    const hiddenKeys = new Set(JSON.parse(localStorage.getItem("lanradar_hidden") || "[]"));

    const SPEED_META = {
      slow:   { label: "Wolny",    cooldownTicks: 24, sweepScan: 0.017, sweepIdle: 0.008 },
      normal: { label: "Normalny", cooldownTicks: 12, sweepScan: 0.026, sweepIdle: 0.011 },
      fast:   { label: "Szybki",   cooldownTicks: 5,  sweepScan: 0.036, sweepIdle: 0.014 },
      turbo:  { label: "Turbo",    cooldownTicks: 2,  sweepScan: 0.048, sweepIdle: 0.018 }
    };
    const TYPE_COLORS = {
      truenas: "#00b4ff", router: "#f59e0b", pc: "#22d3ee", laptop: "#38bdf8",
      server: "#a78bfa", mobile: "#10b981", tv: "#fb923c", console: "#f97316",
      iot: "#f472b6", printer: "#e879f9", device: "#60a5fa"
    };
    const TYPE_LABELS = {
      truenas: "SERWER TRUENAS", router: "ROUTER / BRAMA", pc: "KOMPUTER PC", laptop: "LAPTOP",
      server: "SERWER / HOMELAB", mobile: "SMARTFON / MOBILNE", tv: "SMART TV / AUDIO",
      console: "KONSOLA DO GIER", iot: "SMART HOME / IoT", printer: "DRUKARKA", device: "URZĄDZENIE SIECIOWE"
    };

    const state = {
      liveMode: true, hideUnknown: true, speed: "normal", scanning: false,
      localIp: "", gateway: "", subnet: "", allDevices: new Map(), nodes: [],
      spawnQueue: [], pulses: [], ripples: [], sparks: [], ghostBlips: [], ambientWaves: [], stars: [],
      selectedIp: null, hoverIp: null, sweepAngle: 0, prevSweepAngle: 0,
      dashOffset: 0, tick: 0, lastProbeSeq: 0, probeTotal: 0, rescanCooldown: 0
    };

    const canvas = document.getElementById("radar");
    const ctx = canvas.getContext("2d");
    const snifferBody = document.getElementById("snifferBody");
    const termOut = document.getElementById("termOut");
    const termInput = document.getElementById("termInput");
    const toastWrap = document.getElementById("toastWrap");

    const getDevKey = dev => (dev.mac && dev.mac !== "-" && dev.mac !== "LOCAL") ? dev.mac : dev.ip;
    const getDisplayName = dev => customNames[getDevKey(dev)] || dev.hostname;

    function isDeviceVisible(dev) {
      if (dev.is_gateway || dev.is_local || dev.is_truenas) return true;
      if (hiddenKeys.has(getDevKey(dev)) || hiddenKeys.has(dev.ip)) return false;
      if (state.hideUnknown && !dev.is_known && !customNames[getDevKey(dev)]) return false;
      return true;
    }

    function saveHidden() {
      localStorage.setItem("lanradar_hidden", JSON.stringify(Array.from(hiddenKeys)));
      const btn = document.getElementById("restoreBtn");
      btn.textContent = `Ukryte (${hiddenKeys.size})`;
      btn.style.display = hiddenKeys.size > 0 ? "inline-block" : "none";
    }

    function logTerm(text, cls = "") {
      const div = document.createElement("div");
      div.className = "term-line " + cls; div.textContent = text;
      termOut.appendChild(div);
      if (termOut.children.length > 160) termOut.firstChild.remove();
      termOut.scrollTop = termOut.scrollHeight;
    }

    function showToast(msg, isOff = false) {
      const el = document.createElement("div");
      el.className = "toast" + (isOff ? " off" : ""); el.textContent = msg;
      toastWrap.appendChild(el); setTimeout(() => el.remove(), 4900);
    }

    function addProbes(list, force = false) {
      for (const p of asArr(list)) {
        if (!force && p.seq && p.seq <= state.lastProbeSeq) continue;
        if (p.seq) state.lastProbeSeq = Math.max(state.lastProbeSeq, p.seq);
        state.probeTotal++;
        const tr = document.createElement("tr"); tr.className = "row-new";
        tr.innerHTML = `<td style="color:#6c83a6">${p.time}</td><td class="p-${p.proto}">${p.proto}</td><td>${p.target}</td><td style="color:#d6e4f7">${p.info}</td><td style="color:#22d3ee">${p.latency}</td>`;
        snifferBody.prepend(tr);
        if (snifferBody.children.length > 110) snifferBody.lastChild.remove();
      }
      document.getElementById("probeCount").textContent = `${state.probeTotal} zdarzeń`;
    }

    function getCurveControl(a, b, curveSign = 1) {
      const mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
      const dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1;
      const offset = Math.min(34, len * 0.14) * curveSign;
      return { cx: mx - (dy / len) * offset, cy: my + (dx / len) * offset };
    }

    function spawnPulse(fromIp, toIp, color = "#22d3ee", speed = 0.012) {
      const a = state.nodes.find(n => n.ip === fromIp && !n.removing) || state.nodes[0];
      const b = state.nodes.find(n => n.ip === toIp && !n.removing);
      if (!a || !b || a === b) return;
      state.pulses.push({ from: a, to: b, t: 0, speed: speed + Math.random() * 0.005, color, curveSign: a.is_gateway ? (b.curveSign || 1) : -(a.curveSign || 1) });
    }

    function spawnRipple(x, y, color = "#22d3ee", maxR = 78, lineWidth = 1.8) {
      state.ripples.push({ x, y, r: 6, maxR, alpha: 0.85, color, lineWidth, grow: 1.1 });
    }

    function spawnSparks(x, y, color = "#22d3ee", count = 14) {
      for (let i = 0; i < count; i++) {
        const ang = Math.random() * Math.PI * 2, spd = 0.6 + Math.random() * 2.0;
        state.sparks.push({ x, y, vx: Math.cos(ang) * spd, vy: Math.sin(ang) * spd, life: 1, decay: 0.011 + Math.random() * 0.013, size: 1.4 + Math.random() * 2.0, color });
      }
    }

    function initStars() {
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      state.stars = [];
      for (let i = 0; i < 52; i++) {
        state.stars.push({ x: Math.random() * w, y: Math.random() * h, vx: (Math.random() - 0.5) * 0.14, vy: (Math.random() - 0.5) * 0.14, r: 0.8 + Math.random() * 1.5, a: 0.1 + Math.random() * 0.28, phase: Math.random() * Math.PI * 2 });
      }
    }

    function resizeCanvas() {
      const rect = canvas.parentElement.getBoundingClientRect();
      canvas.width = rect.width * devicePixelRatio; canvas.height = rect.height * devicePixelRatio;
      ctx.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
      initStars(); recomputeTargets();
    }
    window.addEventListener("resize", resizeCanvas);

    function recomputeTargets() {
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      const cx = w / 2, cy = h / 2, maxOrbit = Math.min(w, h) * 0.37;
      const active = state.nodes.filter(n => !n.removing);
      const gw = active.find(n => n.is_gateway) || active[0];
      const others = active.filter(n => n !== gw);
      if (gw) { gw.tx = cx; gw.ty = cy; gw.angle = 0; }
      const count = others.length;
      others.forEach((n, i) => {
        const ang = (i / Math.max(1, count)) * Math.PI * 2 - Math.PI / 2;
        const ringFactor = count > 6 ? (i % 2 === 0 ? 1.0 : 0.67) : 0.86;
        n.angle = (ang + Math.PI * 2) % (Math.PI * 2);
        n.curveSign = (i % 2 === 0) ? 1 : -1;
        n.tx = cx + Math.cos(ang) * maxOrbit * ringFactor;
        n.ty = cy + Math.sin(ang) * maxOrbit * ringFactor;
      });
    }

    function syncVisibleNodes() {
      let visibleCount = 0, appTotal = 0;
      const wantedIps = new Set();
      for (const dev of state.allDevices.values()) {
        if (!isDeviceVisible(dev)) continue;
        wantedIps.add(dev.ip); visibleCount++; appTotal += asArr(dev.services).length;
        const existingNode = state.nodes.find(n => n.ip === dev.ip && !n.removing);
        const queued = state.spawnQueue.some(q => q.ip === dev.ip);
        if (!existingNode && !queued) state.spawnQueue.push(dev);
        else if (existingNode) {
          const improved = (existingNode.hostname !== dev.hostname || existingNode.vendor !== dev.vendor || asArr(existingNode.services).length !== asArr(dev.services).length);
          Object.assign(existingNode, dev);
          if (improved) { existingNode.flash = 0.95; spawnRipple(existingNode.x, existingNode.y, TYPE_COLORS[existingNode.type], 62, 1.6); }
          if (state.selectedIp === dev.ip) openDeviceCard(existingNode);
        }
      }
      for (const node of state.nodes) {
        if (!node.removing && !wantedIps.has(node.ip)) {
          node.removing = true; spawnSparks(node.x, node.y, "#ef4444", 10);
          if (state.selectedIp === node.ip) closeDeviceCard();
        }
      }
      state.spawnQueue = state.spawnQueue.filter(q => wantedIps.has(q.ip));
      document.getElementById("hudCount").textContent = visibleCount;
      document.getElementById("hudApps").textContent = appTotal;
    }

    function processSpawnQueue() {
      if (!state.spawnQueue.length) return;
      const dev = state.spawnQueue.shift();
      if (!isDeviceVisible(dev) || state.nodes.some(n => n.ip === dev.ip && !n.removing)) return;
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      const cx = w / 2, cy = h / 2, color = TYPE_COLORS[dev.type] || TYPE_COLORS.device;
      const node = { ...dev, x: cx, y: cy, vx: 0, vy: 0, tx: cx, ty: cy, scale: 0.02, scaleVel: 0, flash: 1.0, newBadge: 1.0, removing: false, phase: Math.random() * Math.PI * 2, angle: 0, curveSign: 1 };
      if (dev.is_gateway) state.nodes.unshift(node); else state.nodes.push(node);
      recomputeTargets();
      spawnRipple(cx, cy, color, 115, 2.2); spawnSparks(cx, cy, color, 14);
      setTimeout(() => {
        if (!node.removing) {
          spawnRipple(node.tx, node.ty, color, 72, 1.8); spawnSparks(node.tx, node.ty, color, 12);
          if (!dev.is_gateway) spawnPulse(state.gateway, dev.ip, color, 0.015);
        }
      }, 420);
      const label = getDisplayName(dev), svcs = asArr(dev.services);
      logTerm(`[+ONLINE] ${label} (${dev.ip}) • ${dev.vendor}${svcs.length ? ` (${svcs.length} usług)` : ""}`, "t-ok");
      if (state.nodes.length > 2) showToast(`+ Wykryto: ${label}${svcs.length ? ` (${svcs.length} usług)` : ""}`);
    }
    setInterval(processSpawnQueue, 270);

    setInterval(() => {
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      state.ambientWaves.push({ r: 16, maxR: Math.min(w, h) * 0.46, alpha: 0.26 });
    }, 3400);

    function drawNodeIcon(type, x, y, color, s) {
      ctx.save(); ctx.translate(x, y); ctx.scale(s, s);
      ctx.strokeStyle = color; ctx.fillStyle = color; ctx.lineWidth = 1.6; ctx.lineCap = "round"; ctx.lineJoin = "round";
      if (type === "truenas") {
        ctx.strokeRect(-7.5, -7, 15, 14);
        ctx.beginPath(); ctx.moveTo(-7.5, -2.3); ctx.lineTo(7.5, -2.3); ctx.moveTo(-7.5, 2.3); ctx.lineTo(7.5, 2.3); ctx.stroke();
        ctx.beginPath(); ctx.arc(-4.2, -4.6, 1, 0, Math.PI * 2); ctx.arc(-4.2, 0, 1, 0, Math.PI * 2); ctx.arc(-4.2, 4.6, 1, 0, Math.PI * 2); ctx.fill();
      } else if (type === "router") {
        ctx.strokeRect(-7, 1, 14, 5);
        ctx.beginPath(); ctx.moveTo(-4, 1); ctx.lineTo(-4, -5); ctx.moveTo(4, 1); ctx.lineTo(4, -5); ctx.arc(0, -4, 4.2, Math.PI * 1.15, Math.PI * 1.85); ctx.stroke();
      } else if (type === "pc") {
        ctx.strokeRect(-7, -6, 14, 9); ctx.beginPath(); ctx.moveTo(-3.5, 6); ctx.lineTo(3.5, 6); ctx.moveTo(0, 3); ctx.lineTo(0, 6); ctx.stroke();
      } else if (type === "laptop") {
        ctx.strokeRect(-6, -5, 12, 8); ctx.beginPath(); ctx.moveTo(-8, 5); ctx.lineTo(8, 5); ctx.stroke();
      } else if (type === "server") {
        ctx.strokeRect(-6, -6.5, 12, 5); ctx.strokeRect(-6, 1, 12, 5);
        ctx.beginPath(); ctx.arc(-3, -4, 1, 0, Math.PI * 2); ctx.arc(-3, 3.5, 1, 0, Math.PI * 2); ctx.fill();
      } else if (type === "mobile") {
        ctx.strokeRect(-4.5, -7, 9, 14); ctx.beginPath(); ctx.arc(0, 4.5, 1, 0, Math.PI * 2); ctx.fill();
      } else if (type === "tv") {
        ctx.strokeRect(-7.5, -5.5, 15, 9.5); ctx.beginPath(); ctx.moveTo(-4, 6.5); ctx.lineTo(4, 6.5); ctx.stroke();
      } else if (type === "console") {
        ctx.beginPath(); ctx.roundRect(-7.5, -4, 15, 8, 4); ctx.stroke();
        ctx.beginPath(); ctx.moveTo(-4.5, 0); ctx.lineTo(-2, 0); ctx.moveTo(-3.25, -1.25); ctx.lineTo(-3.25, 1.25); ctx.stroke();
        ctx.beginPath(); ctx.arc(3.5, -0.8, 0.9, 0, Math.PI * 2); ctx.arc(5, 0.8, 0.9, 0, Math.PI * 2); ctx.fill();
      } else if (type === "printer") {
        ctx.strokeRect(-4.5, -6.5, 9, 4); ctx.strokeRect(-7, -2.5, 14, 6); ctx.strokeRect(-4, 3.5, 8, 3.5);
      } else if (type === "iot") {
        ctx.strokeRect(-4.5, -4.5, 9, 9);
        ctx.beginPath(); ctx.moveTo(-7,-2); ctx.lineTo(-4.5,-2); ctx.moveTo(-7,2); ctx.lineTo(-4.5,2); ctx.moveTo(4.5,-2); ctx.lineTo(7,-2); ctx.moveTo(4.5,2); ctx.lineTo(7,2); ctx.moveTo(0,-7); ctx.lineTo(0,-4.5); ctx.moveTo(0,4.5); ctx.lineTo(0,7); ctx.stroke();
      } else {
        ctx.beginPath(); ctx.arc(0, 0, 4.5, 0, Math.PI * 2); ctx.stroke(); ctx.beginPath(); ctx.arc(0, 0, 1.5, 0, Math.PI * 2); ctx.fill();
      }
      ctx.restore();
    }

    function drawRadar() {
      state.tick += 0.016; state.dashOffset -= 0.28;
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      const cx = w / 2, cy = h / 2, maxR = Math.min(w, h) * 0.455;
      ctx.clearRect(0, 0, w, h);

      const breath = 0.5 + 0.5 * Math.sin(state.tick * 0.7);
      const neb = ctx.createRadialGradient(cx, cy, 10, cx, cy, maxR * (0.85 + breath * 0.12));
      neb.addColorStop(0, `rgba(34, 211, 238, ${0.07 + breath * 0.04})`);
      neb.addColorStop(0.5, `rgba(0, 149, 213, ${0.03 + breath * 0.02})`);
      neb.addColorStop(1, "rgba(4, 7, 15, 0)");
      ctx.fillStyle = neb; ctx.fillRect(0, 0, w, h);

      for (let i = 0; i < state.stars.length; i++) {
        const st = state.stars[i]; st.x = (st.x + st.vx + w) % w; st.y = (st.y + st.vy + h) % h;
        const tw = 0.65 + 0.35 * Math.sin(state.tick * 1.4 + st.phase);
        ctx.fillStyle = `rgba(148, 215, 255, ${st.a * tw})`; ctx.beginPath(); ctx.arc(st.x, st.y, st.r, 0, Math.PI * 2); ctx.fill();
        for (let j = i + 1; j < state.stars.length; j++) {
          const st2 = state.stars[j], dist = Math.hypot(st.x - st2.x, st.y - st2.y);
          if (dist < 95) { ctx.strokeStyle = `rgba(56, 189, 248, ${(1 - dist / 95) * 0.055})`; ctx.lineWidth = 0.8; ctx.beginPath(); ctx.moveTo(st.x, st.y); ctx.lineTo(st2.x, st2.y); ctx.stroke(); }
        }
      }

      ctx.save(); ctx.translate(cx, cy);
      ctx.rotate(state.tick * 0.08); ctx.strokeStyle = "rgba(34, 211, 238, 0.16)"; ctx.lineWidth = 1.4;
      for (let i = 0; i < 4; i++) { ctx.beginPath(); ctx.arc(0, 0, maxR + 9, i * Math.PI / 2 + 0.18, i * Math.PI / 2 + 0.95); ctx.stroke(); }
      ctx.rotate(-state.tick * 0.19); ctx.strokeStyle = "rgba(16, 185, 129, 0.14)"; ctx.setLineDash([4, 10]); ctx.beginPath(); ctx.arc(0, 0, maxR * 0.62, 0, Math.PI * 2); ctx.stroke();
      ctx.rotate(state.tick * 0.25); ctx.strokeStyle = "rgba(0, 180, 255, 0.14)"; ctx.setLineDash([2, 12]); ctx.beginPath(); ctx.arc(0, 0, maxR * 0.31, 0, Math.PI * 2); ctx.stroke();
      ctx.setLineDash([]); ctx.restore();

      ctx.strokeStyle = "rgba(34, 211, 238, 0.1)"; ctx.lineWidth = 1;
      for (let i = 1; i <= 4; i++) { ctx.beginPath(); ctx.arc(cx, cy, (maxR / 4) * i, 0, Math.PI * 2); ctx.stroke(); }
      ctx.beginPath(); ctx.moveTo(cx - maxR, cy); ctx.lineTo(cx + maxR, cy); ctx.moveTo(cx, cy - maxR); ctx.lineTo(cx, cy + maxR); ctx.stroke();
      for (let deg = 0; deg < 360; deg += 15) {
        const rad = deg * Math.PI / 180, inner = (deg % 90 === 0) ? maxR - 11 : (deg % 30 === 0 ? maxR - 6 : maxR - 3);
        ctx.strokeStyle = (deg % 90 === 0) ? "rgba(34,211,238,0.34)" : "rgba(34,211,238,0.14)";
        ctx.beginPath(); ctx.moveTo(cx + Math.cos(rad) * inner, cy + Math.sin(rad) * inner); ctx.lineTo(cx + Math.cos(rad) * maxR, cy + Math.sin(rad) * maxR); ctx.stroke();
      }

      for (let i = state.ambientWaves.length - 1; i >= 0; i--) {
        const aw = state.ambientWaves[i]; aw.r += 0.9; aw.alpha = Math.max(0, 0.24 * (1 - aw.r / aw.maxR));
        if (aw.r >= aw.maxR) { state.ambientWaves.splice(i, 1); continue; }
        ctx.strokeStyle = `rgba(34, 211, 238, ${aw.alpha})`; ctx.lineWidth = 1.4; ctx.beginPath(); ctx.arc(cx, cy, aw.r, 0, Math.PI * 2); ctx.stroke();
      }

      const sm = SPEED_META[state.speed] || SPEED_META.normal;
      state.prevSweepAngle = state.sweepAngle;
      state.sweepAngle = (state.sweepAngle + (state.scanning ? sm.sweepScan : sm.sweepIdle)) % (Math.PI * 2);
      if (state.scanning && Math.random() < 0.22) {
        const rRand = maxR * (0.28 + Math.random() * 0.68);
        state.ghostBlips.push({ x: cx + Math.cos(state.sweepAngle) * rRand, y: cy + Math.sin(state.sweepAngle) * rRand, alpha: 0.7, r: 1.8 + Math.random() * 2 });
      }
      const grad = ctx.createConicGradient(state.sweepAngle, cx, cy);
      grad.addColorStop(0, state.scanning ? "rgba(34,211,238,0.28)" : "rgba(34,211,238,0.14)");
      grad.addColorStop(0.2, "rgba(34,211,238,0)"); grad.addColorStop(1, "rgba(34,211,238,0)");
      ctx.fillStyle = grad; ctx.beginPath(); ctx.moveTo(cx, cy); ctx.arc(cx, cy, maxR, state.sweepAngle, state.sweepAngle + 1.25); ctx.closePath(); ctx.fill();
      ctx.strokeStyle = state.scanning ? "rgba(103,232,249,0.75)" : "rgba(34,211,238,0.36)";
      ctx.lineWidth = 1.8; ctx.shadowColor = "#22d3ee"; ctx.shadowBlur = 10;
      ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(cx + Math.cos(state.sweepAngle) * maxR, cy + Math.sin(state.sweepAngle) * maxR); ctx.stroke(); ctx.shadowBlur = 0;

      for (let i = state.ghostBlips.length - 1; i >= 0; i--) {
        const b = state.ghostBlips[i]; b.alpha -= 0.011; if (b.alpha <= 0) { state.ghostBlips.splice(i, 1); continue; }
        ctx.fillStyle = `rgba(34, 211, 238, ${b.alpha})`; ctx.beginPath(); ctx.arc(b.x, b.y, b.r, 0, Math.PI * 2); ctx.fill();
      }
      for (let i = state.ripples.length - 1; i >= 0; i--) {
        const rp = state.ripples[i]; rp.r += rp.grow; rp.alpha -= 0.012; if (rp.alpha <= 0 || rp.r > rp.maxR) { state.ripples.splice(i, 1); continue; }
        ctx.strokeStyle = rp.color; ctx.globalAlpha = rp.alpha; ctx.lineWidth = rp.lineWidth; ctx.beginPath(); ctx.arc(rp.x, rp.y, rp.r, 0, Math.PI * 2); ctx.stroke(); ctx.globalAlpha = 1;
      }

      const centerNode = state.nodes[0];
      if (centerNode) {
        for (let i = 1; i < state.nodes.length; i++) {
          const n = state.nodes[i], color = TYPE_COLORS[n.type] || TYPE_COLORS.device;
          const active = (n.ip === state.selectedIp || n.ip === state.hoverIp), ctrl = getCurveControl(centerNode, n, n.curveSign || 1);
          ctx.save();
          ctx.strokeStyle = color; ctx.globalAlpha = (active ? 0.22 : 0.08 + n.flash * 0.18) * Math.min(1, n.scale); ctx.lineWidth = active ? 5 : 3;
          ctx.beginPath(); ctx.moveTo(centerNode.x, centerNode.y); ctx.quadraticCurveTo(ctrl.cx, ctrl.cy, n.x, n.y); ctx.stroke();
          ctx.setLineDash(active ? [8, 6] : [4, 8]); ctx.lineDashOffset = state.dashOffset * (active ? 2.1 : 1.0);
          ctx.strokeStyle = active ? color : (n.flash > 0.2 ? color : "rgba(96, 165, 250, 0.34)");
          ctx.globalAlpha = (active ? 0.92 : 0.4 + n.flash * 0.5) * Math.min(1, n.scale); ctx.lineWidth = active ? 2.1 : 1.25;
          ctx.beginPath(); ctx.moveTo(centerNode.x, centerNode.y); ctx.quadraticCurveTo(ctrl.cx, ctrl.cy, n.x, n.y); ctx.stroke();
          ctx.restore();
        }
      }

      for (let i = state.pulses.length - 1; i >= 0; i--) {
        const p = state.pulses[i]; p.t += p.speed;
        if (p.t >= 1) { spawnRipple(p.to.x, p.to.y, p.color, 40, 1.3); state.pulses.splice(i, 1); continue; }
        const ctrl = getCurveControl(p.from, p.to, p.curveSign);
        const evalQ = t => { const u = 1 - t; return { x: u*u*p.from.x + 2*u*t*ctrl.cx + t*t*p.to.x, y: u*u*p.from.y + 2*u*t*ctrl.cy + t*t*p.to.y }; };
        const head = evalQ(p.t), tail = evalQ(Math.max(0, p.t - 0.15));
        const lg = ctx.createLinearGradient(tail.x, tail.y, head.x, head.y);
        lg.addColorStop(0, "rgba(0,0,0,0)"); lg.addColorStop(1, p.color);
        ctx.strokeStyle = lg; ctx.lineWidth = 2.8; ctx.beginPath(); ctx.moveTo(tail.x, tail.y); ctx.lineTo(head.x, head.y); ctx.stroke();
        ctx.fillStyle = "#ffffff"; ctx.shadowColor = p.color; ctx.shadowBlur = 14; ctx.beginPath(); ctx.arc(head.x, head.y, 3.2, 0, Math.PI * 2); ctx.fill(); ctx.shadowBlur = 0;
      }

      for (let i = state.sparks.length - 1; i >= 0; i--) {
        const sp = state.sparks[i]; sp.x += sp.vx; sp.y += sp.vy; sp.vx *= 0.965; sp.vy *= 0.965; sp.life -= sp.decay;
        if (sp.life <= 0) { state.sparks.splice(i, 1); continue; }
        ctx.fillStyle = sp.color; ctx.globalAlpha = sp.life; ctx.beginPath(); ctx.arc(sp.x, sp.y, sp.size * sp.life, 0, Math.PI * 2); ctx.fill(); ctx.globalAlpha = 1;
      }

      for (let i = state.nodes.length - 1; i >= 0; i--) {
        const n = state.nodes[i], bobY = n.is_gateway ? 0 : Math.sin(state.tick * 1.15 + n.phase) * 3.0;
        n.vx = (n.vx + (n.tx - n.x) * 0.048) * 0.80; n.vy = (n.vy + ((n.ty + bobY) - n.y) * 0.048) * 0.80;
        n.x += n.vx; n.y += n.vy;
        const targetScale = n.removing ? 0 : ((n.ip === state.hoverIp || n.ip === state.selectedIp) ? 1.14 : 1.0);
        n.scaleVel = (n.scaleVel + (targetScale - n.scale) * 0.095) * 0.78; n.scale = Math.max(0, n.scale + n.scaleVel);
        if (n.removing && n.scale < 0.06) { state.nodes.splice(i, 1); recomputeTargets(); continue; }

        if (!n.is_gateway && !n.removing) {
          const prevA = state.prevSweepAngle, curA = state.sweepAngle;
          const hitSweep = (prevA < curA) ? (n.angle >= prevA && n.angle <= curA) : (n.angle >= prevA || n.angle <= curA);
          if (hitSweep) {
            n.flash = 0.95; spawnRipple(n.x, n.y, TYPE_COLORS[n.type] || "#22d3ee", 48, 1.3);
            if (Math.random() < 0.55) spawnPulse(n.ip, state.gateway, TYPE_COLORS[n.type] || "#22d3ee", 0.013);
          }
        }
        n.flash = Math.max(0, n.flash - 0.012); n.newBadge = Math.max(0, n.newBadge - 0.0022);

        const color = TYPE_COLORS[n.type] || TYPE_COLORS.device;
        const r = (n.is_gateway ? 23 : (n.is_truenas ? 22 : 18)) * n.scale;
        const isSel = n.ip === state.selectedIp, isHov = n.ip === state.hoverIp, svcs = asArr(n.services);

        if (svcs.length > 0 && n.scale > 0.5) {
          const orbitR = r + 15;
          ctx.save(); ctx.strokeStyle = "rgba(0, 180, 255, 0.25)"; ctx.setLineDash([2, 4]);
          ctx.beginPath(); ctx.arc(n.x, n.y, orbitR, 0, Math.PI * 2); ctx.stroke(); ctx.setLineDash([]);
          const maxSat = Math.min(8, svcs.length);
          for (let sIdx = 0; sIdx < maxSat; sIdx++) {
            const ang = state.tick * 0.55 + (sIdx / maxSat) * Math.PI * 2;
            ctx.fillStyle = "#38bdf8"; ctx.shadowColor = "#00b4ff"; ctx.shadowBlur = 8;
            ctx.beginPath(); ctx.arc(n.x + Math.cos(ang) * orbitR, n.y + Math.sin(ang) * orbitR, 3.1 * n.scale, 0, Math.PI * 2); ctx.fill();
          }
          ctx.restore();
        }

        if (isSel || isHov) {
          ctx.save(); ctx.translate(n.x, n.y); ctx.rotate(state.tick * 0.85);
          ctx.strokeStyle = isSel ? "#ffffff" : color; ctx.lineWidth = 1.6;
          for (let k = 0; k < 4; k++) { ctx.beginPath(); ctx.arc(0, 0, r + 9, k * Math.PI / 2 + 0.25, k * Math.PI / 2 + 1.05); ctx.stroke(); }
          ctx.rotate(-state.tick * 1.5); ctx.strokeStyle = color; ctx.globalAlpha = 0.45;
          ctx.beginPath(); ctx.arc(0, 0, r + 14, 0, Math.PI * 0.6); ctx.stroke();
          ctx.beginPath(); ctx.arc(0, 0, r + 14, Math.PI, Math.PI * 1.6); ctx.stroke();
          ctx.restore();
        }

        const halo = r + 3.5 + Math.sin(state.tick * 1.6 + n.phase) * 2.5 + n.flash * 7;
        ctx.strokeStyle = color; ctx.globalAlpha = (0.2 + n.flash * 0.55) * Math.min(1, n.scale); ctx.lineWidth = 1.4 + n.flash * 1.3;
        ctx.beginPath(); ctx.arc(n.x, n.y, halo, 0, Math.PI * 2); ctx.stroke(); ctx.globalAlpha = 1;

        ctx.fillStyle = n.flash > 0.35 ? "rgba(16, 34, 58, 0.98)" : "#080f1d";
        ctx.strokeStyle = n.flash > 0.65 ? "#ffffff" : color; ctx.lineWidth = 2.3; ctx.shadowColor = color; ctx.shadowBlur = isSel ? 24 : (10 + n.flash * 16);
        ctx.beginPath(); ctx.arc(n.x, n.y, r, 0, Math.PI * 2); ctx.fill(); ctx.stroke(); ctx.shadowBlur = 0;

        drawNodeIcon(n.type, n.x, n.y, n.flash > 0.7 ? "#ffffff" : color, n.scale * (n.is_gateway || n.is_truenas ? 1.15 : 0.96));

        if (n.latency !== null && n.latency !== undefined && n.scale > 0.5) {
          ctx.fillStyle = "#10b981"; ctx.shadowColor = "#10b981"; ctx.shadowBlur = 7;
          ctx.beginPath(); ctx.arc(n.x + r * 0.72, n.y - r * 0.72, 3.2, 0, Math.PI * 2); ctx.fill(); ctx.shadowBlur = 0;
        }

        if (svcs.length > 0 && n.scale > 0.5) {
          ctx.save(); const bx = n.x, by = n.y - r - 13; ctx.fillStyle = "#0095d5";
          ctx.beginPath(); ctx.roundRect(bx - 28, by - 8, 56, 15, 5); ctx.fill();
          ctx.fillStyle = "#ffffff"; ctx.font = "800 9px Consolas, monospace"; ctx.textAlign = "center"; ctx.fillText(`${svcs.length} USŁUG`, bx, by + 3); ctx.restore();
        } else if (n.newBadge > 0.05 && n.scale > 0.4) {
          ctx.save(); ctx.globalAlpha = Math.min(1, n.newBadge * 2); ctx.fillStyle = "#10b981";
          const bx = n.x, by = n.y - r - 13; ctx.beginPath(); ctx.roundRect(bx - 20, by - 8, 40, 15, 4); ctx.fill();
          ctx.fillStyle = "#03140d"; ctx.font = "800 9px Consolas, monospace"; ctx.textAlign = "center"; ctx.fillText("NOWE", bx, by + 3); ctx.restore();
        }

        if (n.scale > 0.45) {
          const nameText = getDisplayName(n).slice(0, 22);
          const subText = svcs.length
            ? `${n.vendor} • ${svcs.slice(0, 2).map(s => s.name).join(", ")}${svcs.length > 2 ? " +" : ""}`.slice(0, 28)
            : (n.latency !== null && n.latency !== undefined ? `${n.ip} • ${n.latency}ms` : n.ip);
          ctx.font = "600 11px Segoe UI, sans-serif"; const w1 = ctx.measureText(nameText).width;
          ctx.font = "10px Consolas, monospace"; const w2 = ctx.measureText(subText).width;
          const boxW = Math.max(w1, w2) + 16, boxY = n.y + r + (svcs.length ? 16 : 7);

          ctx.save(); ctx.globalAlpha = Math.min(1, n.scale);
          ctx.fillStyle = "rgba(5, 9, 19, 0.84)"; ctx.strokeStyle = isSel ? color : "rgba(24, 37, 61, 0.92)"; ctx.lineWidth = 1;
          ctx.beginPath(); ctx.roundRect(n.x - boxW / 2, boxY, boxW, 30, 6); ctx.fill(); ctx.stroke();
          ctx.textAlign = "center";
          ctx.fillStyle = "#eef6ff"; ctx.font = "600 11px Segoe UI, sans-serif"; ctx.fillText(nameText, n.x, boxY + 12.5);
          ctx.fillStyle = color; ctx.font = "10px Consolas, monospace"; ctx.fillText(subText, n.x, boxY + 24.5);
          ctx.restore();
        }
      }
      requestAnimationFrame(drawRadar);
    }

    canvas.addEventListener("mousemove", e => {
      const rect = canvas.getBoundingClientRect(), mx = e.clientX - rect.left, my = e.clientY - rect.top;
      const hit = state.nodes.find(n => !n.removing && Math.hypot(n.x - mx, n.y - my) < 28);
      state.hoverIp = hit ? hit.ip : null; canvas.style.cursor = hit ? "pointer" : "default";
    });
    canvas.addEventListener("click", e => {
      const rect = canvas.getBoundingClientRect(), mx = e.clientX - rect.left, my = e.clientY - rect.top;
      const hit = state.nodes.find(n => !n.removing && Math.hypot(n.x - mx, n.y - my) < 28);
      if (hit) { openDeviceCard(hit); spawnRipple(hit.x, hit.y, TYPE_COLORS[hit.type], 74, 2.0); spawnSparks(hit.x, hit.y, TYPE_COLORS[hit.type], 10); }
      else closeDeviceCard();
    });

    function openDeviceCard(dev) {
      state.selectedIp = dev.ip;
      const color = TYPE_COLORS[dev.type] || TYPE_COLORS.device;
      document.getElementById("cName").textContent = getDisplayName(dev);
      const badge = document.getElementById("cBadge");
      badge.textContent = TYPE_LABELS[dev.type] || "URZĄDZENIE"; badge.style.color = color; badge.style.borderColor = color;
      const modelRow = dev.model ? `System / Model: <b>${dev.model}</b><br>` : "";
      document.getElementById("cMeta").innerHTML =
        `Marka sprzętu: <b>${dev.vendor}</b><br>` + modelRow +
        `Adres IP: <b>${dev.ip}</b><br>Adres MAC: <b>${dev.mac}</b><br>` +
        `Opóźnienie: <b>${dev.latency !== null && dev.latency !== undefined ? dev.latency + " ms" : "Aktywne (ARP)"}</b>`;
      document.getElementById("cMacTip").style.display = dev.is_private ? "block" : "none";

      const svcs = asArr(dev.services), svcBox = document.getElementById("cSvcBox"), svcGrid = document.getElementById("cSvcGrid");
      if (svcs.length) {
        svcBox.style.display = "block"; svcGrid.innerHTML = "";
        for (const s of svcs) {
          const el = document.createElement(s.url ? "a" : "span");
          el.className = "svc-pill"; el.innerHTML = `<span class="svc-dot"></span>${s.name}`;
          if (s.url) { el.href = s.url; el.target = "_blank"; }
          svcGrid.appendChild(el);
        }
      } else svcBox.style.display = "none";

      document.getElementById("cHideBtn").style.display = (dev.is_gateway || dev.is_local) ? "none" : "inline-block";
      document.getElementById("deviceCard").style.display = "block";
    }

    function closeDeviceCard() { state.selectedIp = null; document.getElementById("deviceCard").style.display = "none"; }
    document.getElementById("closeCard").onclick = closeDeviceCard;

    document.getElementById("editNameBtn").onclick = () => {
      const node = state.nodes.find(n => n.ip === state.selectedIp); if (!node) return;
      const next = prompt(`Własna nazwa dla ${node.ip} (puste przywraca wykrytą):`, getDisplayName(node));
      if (next === null) return;
      const key = getDevKey(node);
      if (next.trim()) customNames[key] = next.trim(); else delete customNames[key];
      localStorage.setItem("lanradar_names", JSON.stringify(customNames)); openDeviceCard(node);
    };

    document.getElementById("cHideBtn").onclick = () => {
      const node = state.nodes.find(n => n.ip === state.selectedIp); if (!node || node.is_gateway || node.is_local) return;
      hiddenKeys.add(getDevKey(node)); saveHidden();
      logTerm(`[UKRYTO] Usunięto z widoku: ${getDisplayName(node)} (${node.ip})`, "t-warn"); syncVisibleNodes();
    };

    document.getElementById("cleanBtn").onclick = () => {
      state.hideUnknown = !state.hideUnknown;
      const btn = document.getElementById("cleanBtn");
      btn.classList.toggle("active", state.hideUnknown);
      btn.textContent = state.hideUnknown ? "Tylko znane: ON" : "Pokaż wszystkie";
      logTerm(state.hideUnknown ? "[FILTR] Ukryto anonimowe urządzenia bez marki." : "[FILTR] Pokazano wszystkie aktywne urządzenia.", "t-info");
      syncVisibleNodes();
    };

    document.getElementById("restoreBtn").onclick = () => {
      hiddenKeys.clear(); saveHidden(); logTerm("[INFO] Przywrócono ręcznie ukryte urządzenia.", "t-info"); syncVisibleNodes();
    };

    async function setSpeed(mode) {
      if (!SPEED_META[mode]) return;
      state.speed = mode;
      document.querySelectorAll(".spd-btn").forEach(b => b.classList.toggle("active", b.dataset.speed === mode));
      state.rescanCooldown = Math.min(state.rescanCooldown, SPEED_META[mode].cooldownTicks);
      logTerm(`[PRĘDKOŚĆ] Tryb skanowania: ${SPEED_META[mode].label.toUpperCase()}`, "t-info");
      try { await fetch(`/api/speed?mode=${mode}`); } catch {}
    }
    document.querySelectorAll(".spd-btn").forEach(btn => { btn.onclick = () => setSpeed(btn.dataset.speed); });

    async function pollState() {
      try {
        const res = await fetch("/api/state"), data = await res.json();
        const wasScanning = state.scanning;
        state.scanning = !!data.scanning; state.localIp = data.local_ip; state.gateway = data.gateway; state.subnet = data.subnet;
        if (data.speed && data.speed !== state.speed) {
          state.speed = data.speed;
          document.querySelectorAll(".spd-btn").forEach(b => b.classList.toggle("active", b.dataset.speed === state.speed));
        }
        document.getElementById("subnetPill").textContent = `Podsieć: ${data.subnet}`;
        document.getElementById("hudGw").textContent = data.gateway;
        document.getElementById("hudStage").textContent = data.stage;
        document.getElementById("hudPct").textContent = `${data.progress}%`;
        document.getElementById("scanFill").style.width = `${data.progress}%`;
        const scanBtn = document.getElementById("scanBtn");
        scanBtn.disabled = state.scanning; scanBtn.textContent = state.scanning ? "Skan..." : "Skanuj";

        const incoming = asArr(data.devices), incomingSet = new Set(incoming.map(d => d.ip));
        for (const dev of incoming) state.allDevices.set(dev.ip, dev);
        for (const ip of Array.from(state.allDevices.keys())) {
          if (!incomingSet.has(ip)) {
            const old = state.allDevices.get(ip); state.allDevices.delete(ip);
            if (isDeviceVisible(old)) { logTerm(`[-OFFLINE] Rozłączono: ${getDisplayName(old)} (${ip})`, "t-warn"); showToast(`- Rozłączono: ${getDisplayName(old)}`, true); }
          }
        }
        syncVisibleNodes(); addProbes(data.probes);

        const sm = SPEED_META[state.speed] || SPEED_META.normal;
        if (wasScanning && !state.scanning) state.rescanCooldown = sm.cooldownTicks;
        if (state.liveMode && !state.scanning) { if (state.rescanCooldown > 0) state.rescanCooldown--; else triggerScan(true); }
      } catch { document.getElementById("hudStage").textContent = "Rozłączono z silnikiem"; }
    }

    async function triggerScan(silent = false) {
      if (state.scanning) return;
      const sm = SPEED_META[state.speed] || SPEED_META.normal; state.rescanCooldown = sm.cooldownTicks;
      if (!silent) logTerm(`> Start skanu podsieci ${state.subnet} (${sm.label})...`, "t-info");
      const w = canvas.width / devicePixelRatio, h = canvas.height / devicePixelRatio;
      spawnRipple(w / 2, h / 2, "#22d3ee", Math.min(w, h) * 0.46, 2.0);
      try { await fetch("/api/scan/start"); } catch {}
    }

    async function doPing(ip) {
      spawnPulse(state.localIp || state.gateway, ip, "#10b981", 0.018); logTerm(`> ping ${ip}`, "t-info");
      const res = await fetch(`/api/ping?ip=${encodeURIComponent(ip)}`), data = await res.json();
      if (data.error) return logTerm(data.error, "t-err");
      addProbes([data.probe], true);
      if (data.alive) {
        spawnPulse(ip, state.localIp || state.gateway, "#10b981", 0.018);
        const node = state.nodes.find(n => n.ip === ip); if (node) { node.flash = 1.0; spawnSparks(node.x, node.y, "#10b981", 10); }
        logTerm(`Odpowiedź z ${ip}: czas=${data.latency}ms (ONLINE)`, "t-ok");
      } else logTerm(`Brak odpowiedzi z ${ip} (TIMEOUT)`, "t-err");
    }

    async function doAppsScan(ip) {
      spawnPulse(state.localIp || state.gateway, ip, "#00b4ff", 0.018);
      logTerm(`> Skanowanie usług TrueNAS / aplikacji na ${ip} (z 30000-30250)...`, "t-info");
      const btn = document.getElementById("cAppsBtn"); btn.disabled = true; btn.textContent = "Szukam...";
      try {
        const res = await fetch(`/api/apps?ip=${encodeURIComponent(ip)}`), data = await res.json();
        if (data.error) return logTerm(data.error, "t-err");
        addProbes(data.probes, true);
        const svcs = asArr(data.services), dev = state.allDevices.get(ip);
        if (dev) {
          dev.services = svcs;
          if (data.is_truenas || svcs.some(s => /truenas/i.test(s.name))) { dev.is_truenas = true; dev.type = "truenas"; dev.model = "TrueNAS SCALE"; }
          syncVisibleNodes();
        }
        const node = state.nodes.find(n => n.ip === ip);
        if (node) { node.flash = 1.0; spawnRipple(node.x, node.y, "#00b4ff", 80, 2.2); spawnSparks(node.x, node.y, "#00b4ff", 16); if (state.selectedIp === ip) openDeviceCard(node); }
        logTerm(svcs.length ? `[USŁUGI ${ip}] ${svcs.map(s => s.name).join(", ")}` : `Brak aktywnych usług webowych na ${ip}.`, svcs.length ? "t-ok" : "t-muted");
      } finally { btn.disabled = false; btn.textContent = "Odśwież usługi"; }
    }

    document.getElementById("scanBtn").onclick = () => triggerScan(false);
    document.getElementById("liveBtn").onclick = () => {
      state.liveMode = !state.liveMode; const btn = document.getElementById("liveBtn");
      btn.textContent = state.liveMode ? "Auto: ON" : "Auto: OFF"; btn.classList.toggle("active", state.liveMode);
    };
    document.getElementById("cPingBtn").onclick = () => state.selectedIp && doPing(state.selectedIp);
    document.getElementById("cAppsBtn").onclick = () => state.selectedIp && doAppsScan(state.selectedIp);
    document.querySelectorAll(".chip").forEach(b => b.onclick = () => runCommand(b.dataset.cmd));
    document.getElementById("termForm").onsubmit = e => { e.preventDefault(); const v = termInput.value.trim(); if (!v) return; termInput.value = ""; runCommand(v); };

    function runCommand(raw) {
      const [cmd, arg] = raw.trim().split(/\s+/), c = cmd.toLowerCase();
      if (c === "clear") { termOut.innerHTML = ""; return; }
      if (c === "help") { logTerm("Komendy: scan | list | apps IP | ping IP | speed slow|normal|fast|turbo | clear", "t-info"); return; }
      if (c === "scan") { triggerScan(false); return; }
      if (c === "speed" && arg) { if (SPEED_META[arg.toLowerCase()]) setSpeed(arg.toLowerCase()); else logTerm("Tryby: slow, normal, fast, turbo", "t-warn"); return; }
      if (c === "list") {
        const active = state.nodes.filter(n => !n.removing);
        if (!active.length) return logTerm("Trwa skanowanie...", "t-muted");
        active.forEach(d => { const s = asArr(d.services); logTerm(`${d.ip.padEnd(15)} | ${getDisplayName(d).padEnd(20)} | ${d.vendor}${s.length ? " [" + s.map(x => x.name).join(", ") + "]" : ""}`, "t-ok"); });
        return;
      }
      if (c === "ping" && arg) { doPing(arg); return; }
      if (c === "apps" && arg) { doAppsScan(arg); return; }
      logTerm(`Nieznana komenda: ${raw} (wpisz 'help')`, "t-warn");
    }

    saveHidden();
    logTerm("[LANRADAR v5 FINAL] Gotowy — priorytet marek MAC, czyste usługi TrueNAS i filtr zbędnych urządzeń.", "t-info");
    resizeCanvas(); drawRadar(); pollState(); setInterval(pollState, 500);
  </script>
</body>
</html>
