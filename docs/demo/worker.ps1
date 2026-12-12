# Demo service: a background worker without a port.
$n = 0
while ($true) {
    $n++
    "processed job $n"
    Start-Sleep -Seconds 2
}
