---
name: unraid-compose
description: Run the Unraid mini server's compose project maintenance scripts over SSH, including sync, environment preview, start, recreate, image prune and full pipeline.
---

# Unraid Compose

Run only the script the user requested; never update the remote checkout implicitly. Work from the repository root so the SSH configuration and permission rules match. The server checkout at `/boot/config/plugins/compose.manager/projects` may be older than this checkout.

1. Before running a script, inspect its current remote contents and any scripts it invokes. Explain material differences from the local version, including destructive effects and whether failures propagate. If an older version has unexpected effects, stop and ask the user how to proceed. Do not display `.env` contents.
2. Before `00_sync.sh` or `99_all.sh`, inspect tracked changes on the server with `git -C /boot/config/plugins/compose.manager/projects status --porcelain --untracked-files=no`. If there are changes, stop and ask for explicit permission to discard them, identifying the affected paths. Never reset or discard changes without that permission. Both scripts can discard tracked changes; `99_all.sh` also modifies environment files, starts stacks and prunes images, and may continue after failed steps.
3. Use exactly one of the following shell commands, as a standalone tool call, substituting only the listed script name. Do not wrap the command in another shell or bypass a permission prompt. OpenWork's native permission prompt should request approval for `02`, `10`, `11` and `99`; select approval once rather than always to preserve future prompts. If a prompt does not appear when required, stop and report that the protection could not be verified.

```text
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/00_sync.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/01_sync-env-dry-run.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/02_sync-env.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/10_start-all.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/11_recreate_all.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/15_image_prune.sh
ssh -F .opencode/skills/unraid-compose/ssh_config mini bash /boot/config/plugins/compose.manager/projects/99_all.sh
```

`00`, `01` and `15` are configured without a permission prompt for these exact commands. `15` deletes dangling Docker images. Other SSH commands using this configuration, including inspection, may request permission. A changed script after a sync must be inspected again before running it.

4. Report the script, server, exit status, individual failures shown in the output, and any uncertainty. Some scripts report individual failures while exiting successfully; do not infer complete success from the exit status alone. Never claim that a timed-out or disconnected run stopped on the server.

SSH uses the Bitwarden agent and strict host-key checking. On authentication, host-key, or connection failure, stop and report the error; do not disable those protections or retry interactively.

The rules in `opencode.jsonc` protect these exact commands through OpenWork's shell permission system; they are not a server-side security boundary against other SSH invocations, alternate wrappers, later overriding rules, or saved "allow always" approvals.
