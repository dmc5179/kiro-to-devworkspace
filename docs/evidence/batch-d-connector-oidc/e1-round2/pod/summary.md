# Workspace evidence: python

Generated (UTC): 20261212T024208Z
Namespace: `devspaces-user1-devspaces`
Label: e1

| item | value | status |
|---|---|---|
| devworkspace.name | python | INFO |
| outdir | docs/evidence/batch-d-connector-oidc/e1-round2/pod | INFO |
| devworkspace.id | workspace0135b74ee6dd4f8e | INFO |
| devworkspace.phase | Running | PASS |
| pod.name | workspace0135b74ee6dd4f8e-5845bd7894-6ktfw | INFO |
| pod.node | worker-1.cluster.example.internal | INFO |
| pod.phase | Running | PASS |
| pod.scc (expect restricted-v2) | restricted-v2 | PASS |
| pod.container.py.runAsUser | 1001080000 | INFO |
| pod.container.py.runAsNonRoot | true | PASS |
| pod.container.py.allowPrivilegeEscalation | false | PASS |
| pod.container.py.resources.requests | memory=384Mi | INFO |
| pod.container.py.resources.limits | memory=1280Mi | INFO |
| pod.container.che-gateway.runAsUser | 1001080000 | INFO |
| pod.container.che-gateway.runAsNonRoot | true | PASS |
| pod.container.che-gateway.allowPrivilegeEscalation | false | PASS |
| pod.container.che-gateway.resources.requests | cpu=50m,memory=64Mi | INFO |
| pod.container.che-gateway.resources.limits | memory=256Mi | INFO |
| events (pod-scoped) | 23 lines | INFO |
| main container | py (fallback: first container not che-gateway/*-page) | INFO |
| exec: id.txt | collected | PASS |
| exec: ps.txt | collected | PASS |
| exec: kiro-server.txt | collected | PASS |
| exec: home.txt | collected | PASS |
| exec: token-presence.txt | collected | PASS |
| exec: limits.txt | collected | PASS |
| Kiro REH (~/.kiro-server or ~/.kiro-ssh) | installed | PASS |
| kiro auth token file | absent | INFO |
| redaction | env values matching TOKEN\|SECRET\|PASSWORD\|KEY -> <redacted> (devworkspace.yaml, pod.yaml); ps args containing token -> <redacted> | INFO |

## Exact commands run

```text
oc get devworkspace python -n devspaces-user1-devspaces -o json
oc get pod -n devspaces-user1-devspaces -l controller.devfile.io/devworkspace_id=workspace0135b74ee6dd4f8e -o json
oc get events -n devspaces-user1-devspaces --field-selector involvedObject.name=workspace0135b74ee6dd4f8e-5845bd7894-6ktfw --sort-by=.lastTimestamp
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c id\;\ hostname
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c ps\ -eo\ pid\,user\,rss\,args\ --sort=-rss\ \|\ head\ -40
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c for\ d\ in\ \"\$HOME/.kiro-server\"\ \"\$HOME/.kiro-ssh\"\;\ do\ \[\ -d\ \"\$d\"\ \]\ \&\&\ \{\ echo\ \"==\ \$d\"\;\ ls\ -la\ \"\$d\"\;\ ls\ -la\ \"\$d/bin\"\ 2\>/dev/null\;\ du\ -sh\ \"\$d\"\;\ \}\;\ done\;\ true
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c stat\ -c\ \"%A\ %a\ %U:%G\ %n\"\ \"\$HOME\"\ \"\$HOME/.aws\"\ \"\$HOME/.aws/sso\"\ \"\$HOME/.aws/sso/cache\"\ 2\>/dev/null\;\ df\ -h\ \"\$HOME\"\ 2\>/dev/null\;\ findmnt\ -T\ \"\$HOME\"\ 2\>/dev/null\ \|\|\ \{\ mount\ 2\>/dev/null\ \|\ grep\ \"\$HOME\"\;\ true\;\ \}
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c if\ \[\ -f\ \"\$HOME/.aws/sso/cache/kiro-auth-token.json\"\ \]\;\ then\ stat\ -c\ \"%n\ mode=%a\ owner=%U:%G\ size=%s\ bytes\ mtime=%y\"\ \"\$HOME/.aws/sso/cache/kiro-auth-token.json\"\;\ else\ echo\ \"kiro-auth-token.json:\ absent\"\;\ fi
timeout 60 oc exec workspace0135b74ee6dd4f8e-5845bd7894-6ktfw -n devspaces-user1-devspaces -c py -- sh -c cat\ /sys/fs/cgroup/cpu.max\ /sys/fs/cgroup/memory.max\ 2\>/dev/null
```
