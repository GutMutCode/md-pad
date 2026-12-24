---
name: mdpad-workflow
description: Local markdown note-taking and live editor workflow for MdPad. Use when the user asks to read, search, organize, draft, polish, or append notes in MdPad, work with today's daily note, insert _templates snippets, edit the active MdPad editor, or sync the MdPad notes folder.
---

# MdPad Workflow

MdPad manages a local markdown notes folder (`Documents/MdPad` or user-configured folder) with daily notes (`노트/yyyyMMdd.md`), reusable templates (`_templates/*.md`), automatic recovery copies, Git sync, and a live local bridge (Named Pipe on Windows, Unix socket on macOS) to the running MdPad window.

## 1. Check Context First

- Start with `get_workspace_status` when you need the notes folder path, today's note status, recent/session files, template count, or whether MdPad is currently running.
- Start with `get_active_editor` whenever the user talks about what is currently open, selected, or at the cursor in MdPad.

## 2. Live Editor Workflows (When MdPad Is Running)

Use `insert_in_editor` so edits stay inside MdPad's Undo stack (`Ctrl+Z` restores in one step) or appear side-by-side:

| User intent | Recommended tool call |
| --- | --- |
| Rewrite / polish selected text for review | `get_active_editor` → `insert_in_editor(text=..., mode="split_draft")` so the user can compare side-by-side before replacing |
| Insert text or a snippet right at the cursor | `insert_in_editor(text=..., template=..., mode="cursor")` |
| Append a log entry at the bottom of the open doc | `insert_in_editor(text=..., template=..., mode="append")` |
| Open a newly created or referenced note in MdPad | `open_note_in_app(path=..., split_pane=true/false)`, with `heading=...` to go to one section |

If `get_active_editor` reports `app_running: false`, fall back cleanly to file-based tools (`read_note`, `append_note`, `create_note`, `update_section`).

## 3. Daily Notes & `_templates/`

- Pass `path: "today"` to `read_note`, `append_note`, or `open_note_in_app` to target today's daily note (`노트/yyyyMMdd.md`).
- Call `list_templates` to discover available `_templates/*.md` files before rendering or inserting.
- Pass `template: "<name>"` directly to `append_note`, `create_note`, or `insert_in_editor` — `{{date}}`, `{{time}}`, and `{{datetime}}` are substituted automatically with the document's line endings preserved.

## 4. Searching, Reading & Section Updates

- Use `list_notes(query=...)` for filename/path search (supports Korean initial consonants / 초성) and `search_notes(query=...)` for full-text search.
- Use `read_note(path=..., include_outline=true)` to inspect headings (`headings`) and markdown links (`links`) before modifying structure.
- Use `update_section(path=..., heading=..., content=...)` to replace only a single heading's body without touching surrounding sections or line endings.
- If `append_note`, `update_section`, `extract_section` or `set_checkbox` refuses because of unsaved edits (`has_unsaved_edits`), do **not** bypass the guard: either use `insert_in_editor` or ask the user to save in MdPad first.

## 5. Linked Notes & Open Questions

- Use `extract_section(path=..., heading=..., title=...)` when a section has grown into its own topic. It moves the section to a new note, leaves a link behind, and fixes relative links. Do not rebuild this with `create_note` + `update_section`.
- Use `get_backlinks(path=...)` to see which notes lead to a note.
- Use `list_open_checkboxes(query=..., subfolder=...)` for unanswered questions and remaining to-dos across notes, and `set_checkbox(path=..., text=...)` to mark one as done. Mark an item only when the user says it is done or answered.
- `get_backlinks` and `list_open_checkboxes` read saved files, so text still unsaved in MdPad is not included.

## 6. Reading Back & Talking About Writing

- When the user reads their draft and says a spot bothers them, call `add_reading_note(comment=..., quote=...)`. It never touches the draft: notes go to `<name>_읽기메모.md` and MdPad underlines the quoted text. If the user did not say where, use the selection or the visible lines from `get_active_editor`; ask if it is still unclear.
- When the user asks about a word or a reason in the draft, call `find_setting(word=...)` before guessing.
- While talking about the user's writing, call `record_idea(text=..., speaker=..., about=...)` for each decision, idea or open question as it comes up, without waiting to be asked. Keep the user's words, mark your own suggestions with `speaker: "ai"`, use `kind: "decision"` only for what the user clearly settled, and leave out work matters and other people's private lives. Say briefly what you recorded.
- Before drafting or rewriting a scene, call `get_writing_rules(path=...)` and follow the user's own rules.
- When the user analyses a work they liked, use the `작품_분석` template (`render_template`) if it exists and fill it from what they said, marking your own lines with `(AI)`. When a rule comes out of it, add the rule to the rules note under a heading containing `규칙`, and link the analysis in the paragraph right under that heading so the rules panel can jump back to it.
- Keep every draft: call `save_version(path=..., heading=...)` before rewriting a scene in a note, and `save_version(path=..., text=..., title=...)` for each scene draft you write in chat, always with the same title for the same scene. `list_versions` finds them and `compare_version` shows one beside the current text with the differences highlighted.

## 7. Git Sync

- Notes changed through these tools are pushed automatically: by MdPad when it is running, otherwise by the MCP server about a minute after the last change (when Git sync is on). `get_workspace_status` shows `background_push_error` if that failed.

- Only call `sync_notes` when the user explicitly asks to commit, push, or sync their notes.
- If a rebase conflict is reported, stop and tell the user to resolve it in the notes folder rather than forcing anything.
