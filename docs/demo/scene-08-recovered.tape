Output "/root/.cache/adp-demo/frames/08-recovered.mp4"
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

Type "bash scripts/drill-snapshot.sh recovered"
Enter
Wait+Screen@30s /"alerts":\[\]/
Sleep 2500ms
