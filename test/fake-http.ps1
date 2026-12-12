# A tiny HTTP server for the smoke test: answers every request with 200 "ok".
param([Parameter(Mandatory)][int]$Port)

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
"fake-http listening on $Port (SMOKE_VAR=$env:SMOKE_VAR)"
while ($true) {
    $client = $listener.AcceptTcpClient()
    try {
        $stream = $client.GetStream()
        $buf = New-Object byte[] 4096
        [void]$stream.Read($buf, 0, $buf.Length)
        $body = 'ok'
        $resp = "HTTP/1.1 200 OK`r`nContent-Type: text/plain`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n$body"
        $bytes = [Text.Encoding]::ASCII.GetBytes($resp)
        $stream.Write($bytes, 0, $bytes.Length)
        "served a request"
    } catch {
        "error: $($_.Exception.Message)"
    } finally {
        $client.Close()
    }
}
