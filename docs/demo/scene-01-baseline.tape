Output "/root/.cache/adp-demo/frames/01-baseline.mp4"
Set Shell "bash"
Set FontSize 17
Set FontFamily "DejaVu Sans Mono"
Set Theme "TokyoNight"
Set Width 1200
Set Height 800
Set Padding 24
Set TypingSpeed 15ms

Hide
Type "export PATH=$HOME/.local/bin:$PATH PS1='$ '"
Enter
Type "clear"
Enter
Sleep 300ms
Show

Type "kubectl -n argocd get application delivery-api"
Enter
Wait+Screen@15s /Healthy/
Sleep 800ms

Type "kubectl -n delivery get deploy,pods"
Enter
Wait+Screen@15s /Running/
Sleep 800ms

Type "bash scripts/drill-snapshot.sh baseline-healthy"
Enter
Wait+Screen@30s /"alerts":\[\]/
Sleep 2s
