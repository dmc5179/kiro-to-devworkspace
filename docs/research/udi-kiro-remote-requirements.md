# UDI 3.31.5 vs. Kiro remote-host requirements (backlog #2, #12)

Checked 2026-12-07, locally with podman. No cluster.

- Image: `registry.redhat.io/devspaces/udi-rhel9@sha256:8e5097ec1feb967b1ef5b3d222b61226c50dc76da3b65f2a00c5321c33598a8a`.
  From the `devspacesoperator.v3.31.5` CSV `relatedImages` (bundle
  `registry.redhat.io/devspaces/devspaces-operator-bundle:3.31.5`). Every editor definition uses this
  image as its runtime. The devfile now pins it (#12).
- Kiro editor images in the same bundle: `che-code-sshd-kiro` and `che-code-sshd-kiro-page`, both
  `registry.redhat.io/devspaces/code-sshd-rhel9@sha256:76d812af53e07e2f8b0cf958d4d8a2d443d0d8b73ef968316ea8366175c9920c`.
  It is the same image as the VS Code and IBM Bob sshd editors.
- Method: `podman run --network none --user 54321:0` to mimic OpenShift's arbitrary UID with GID 0.
  Rootless podman can't map a real namespace-range UID such as 1000650000, but the result is the same
  for these checks.
- Requirements source: kiro.dev `/docs/ide/remote-development/ssh/`, plus the checks in Kiro 1.6.42's
  built-in remote extension (`resources/app/extensions/kiro-remote/dist/extension.js`).

| Requirement (Kiro built-in Remote SSH) | UDI 3.31.5 | Result |
|---|---|---|
| Linux x64/ARM64, glibc 2.28 or later | x86_64, glibc 2.34 | PASS |
| `/bin/sh stat which flock tar gzip sha256sum diff find id sort readlink` | all in `/usr/bin` (plus `wget`, `curl`, `base64`) | PASS |
| At least 4 GiB free on the filesystem holding `$HOME` | image layer only. On a cluster it depends on whether `$HOME` is the container filesystem or a PVC (`persistUserHome`) | CHECK ON CLUSTER |
| `$HOME` owned by the current UID and not group- or world-writable | `/home/user` is `drwxrwx--- 770 user(10001):root`. The arbitrary UID isn't the owner, and the folder is group-writable by GID 0 | **FAIL** |

## The home-folder check, and when it matters

Kiro's built-in remote extension (`kiro-remote`) walks `$HOME`, `~/.aws`, `~/.aws/sso` and
`~/.aws/sso/cache`. It throws "Unsafe sign-in directory" when a folder isn't owned by
`process.getuid()` or has `mode & 0o022` set. The UI text for the preflight failure is "Kiro could not
verify safe permissions for your home directory on the SSH host… Nothing was installed." OpenShift's
random-UID images make `/home/user` writable by GID 0 on purpose, so they fail this check by design.

Which connection paths hit it:

| Path | Uses `kiro-remote` checks? | Expectation |
|---|---|---|
| Kiro built-in "Connect to Host" (SSH) straight to the pod | Yes | Fails unless `$HOME` is fixed |
| Dev Spaces SSH editor plus `kiro://` handoff through `jeanp413.open-remote-ssh` (allowlisted in Kiro product.json) | No, it uses Open Remote SSH's own server install | Probably OK. Verify (#21) |
| Dev Spaces Connector (`redhat.devspaces-remote-connector`, own `devspaces` resolver) | No | Probably OK. Verify (#22) |

The permission check exists only in `kiro-remote` (`dist/extension.js`, `dist/execHelperMain.js`). The
Kiro agent and authentication extensions read `~/.aws/sso/cache/kiro-auth-token.json` but don't
contain this check (grep of the 1.6.42 bundle).

Possible fixes if a path needs it (untested): a devfile `postStart` that runs `chmod 700 "$HOME"`.
This works only if the UID can chmod a folder it doesn't own, which it can't here (owner 10001), so
it would be a no-op. Alternatives are pointing `HOME` at a folder the workspace UID creates itself, for
example on the `kiro-state` volume, or a custom image.

## Related: sign-in forwarding in Kiro's built-in remote

`kiro-remote` copies the desktop sign-in to the remote **only for social sign-ins** (Google or
GitHub). It requires `authMethod: "social"` and provider `Google` or `Github`, otherwise it raises "A
Google or GitHub Kiro sign-in is required". With an **AWS Builder ID**, the remote window needs its
own sign-in, which matches kiro.dev's "SSH login and Kiro sign-in are separate". The Dev Spaces
Connector copies the token itself regardless of sign-in type (see `devspaces-connector.md`).
