Output "/root/.cache/adp-demo/frames/07-rollback.mp4"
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
Type "cd /root/.cache/adp-demo/git-work"
Enter
Type "clear"
Enter
Sleep 300ms
Show

Type "git revert --no-edit HEAD && git push -q"
Enter
Wait+Screen@15s /1 file changed/
Sleep 500ms

Type "kubectl -n argocd annotate app delivery-api argocd.argoproj.io/refresh=hard --overwrite"
Enter
Wait+Screen@15s /annotated/
Sleep 300ms

Type "kubectl -n argocd wait --for=jsonpath='{.status.sync.revision}'=$(git rev-parse HEAD) app/delivery-api --timeout=60s"
Enter
Wait+Screen@60s /condition met/
Sleep 300ms

Type "kubectl -n delivery rollout status deploy/delivery-api --timeout=90s"
Enter
Wait+Screen@90s /successfully rolled out/
Sleep 2s
