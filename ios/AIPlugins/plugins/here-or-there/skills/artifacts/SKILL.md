---
name: artifacts
description: Publish or update one Here or There (여기저기) 3D layout as a Claude Code Artifact, share its verified link with a requested audience, or prepare a standalone HTML file for Claude Artifacts.
---

Follow [Common export](../share/SKILL.md#common-export) with `target=artifacts`. A local-only request ends there. Creating a private Artifact transfers the layout to claude.ai. Proceed only when the user requests hosting there.

1. Confirm the local UTF-8 `index.html` fits the 16 MiB limit and contains no replacement characters. Claude also limits the rendered page size. Keep the viewer, scripts and compressed model embedded. Never move geometry to an external URL to meet the limit. If too large, offer a lighter model, an empty version if suitable, or Sites. Wait for an authorized change before switching content or service.
2. In a supported claude.ai session, use Claude Code's **Artifact** tool to publish the exact verified file by local path with a neutral title. Use its current input schema. Leave downloads, external connectors and runtime data access disabled. Avoid rewriting the embedded model or pasting it into chat. If the file is outside readable directories, use a verified copy in an isolated local folder. Preserve host file permissions and approval prompts.
3. Create a new private Artifact by default. For an explicit update, attach the requested Artifact via its URL or `/artifacts`, confirm its visibility and use the same destination. Shared links can show updates immediately. Resolve uncertain results in `/artifacts` before retrying.
4. Verify that Claude returned a hosted URL. Where possible, check WebGL 2 display, rotation, plan mode and the requested furniture state. Report any verification limit. A local file, chat preview or session link is insufficient evidence of hosting.
5. Only for a user-requested audience change, use **Share** in the Artifact header and select that audience. Choose **Anyone with the link** only for explicit public sharing. Preserve unrelated permissions. If the account requires the owner to act or restricts public links, report the current visibility and exact remaining step. Copy the confirmed link from Claude and state who can open it.
6. Without the Artifact tool or required account access, keep the file local. Provide its verified link and a short handoff for Claude Code, such as “Create a private Artifact from this index.html unchanged.” Check `/login` for a claude.ai session when appropriate. Never claim a URL or public access without confirmation.
