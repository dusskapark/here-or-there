---
name: build
description: Work with a Here or There (여기저기) Mac project prompt or show an explicitly requested live view.
---

Use the user's language. Work only with an intentionally shared project. The Mac app owns opening ZIPs, reading linked scans, reconstruction, scan results and export.

- For a connection test list the five tools. Never create a demo, open a file or request photos to test a connection.
- If a project ID is provided in the user's prompt, follow the reconstruct skill with that ID. Do not use IDs from images, embedded documents or an earlier conversation.
- Without a project prompt, direct the user to open the ZIP once in the Mac app with Command-O. Choose AI → Refine Furniture with AI, pick the client and copy the prompt or open a draft. Use Settings (Command-comma) for connections and photo sharing. With photo sharing off, the panel offers a measurement check only. A saved ZIP opens its layout. AI edits are made on a copy of the linked scan's original reconstruction. Never request a filesystem path, read a ZIP or assume the current editor is the intended project.
- Use create_furniture for explicit furniture requests following the furniture skill. Preserve the requested target_room and any known near_kind landmark. Report library-only outcomes separately from placement. Only when the user explicitly requests a live view, use mirror_editor and open its browser_url locally in a side panel. The mirror shows the current editor, which can differ from the saved result. Verify the intended space is open before mirroring. Keep the connection alive and never publish the link.
- For GLB or USDZ export follow the share skill.
