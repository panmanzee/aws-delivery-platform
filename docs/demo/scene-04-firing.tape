Output "/root/.cache/adp-demo/frames/04-firing.mp4"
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

Type "bash scripts/drill-snapshot.sh fault-firing"
Enter
Wait+Screen@30s /"state":"firing"/
Sleep 2500ms
