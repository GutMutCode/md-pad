# MdPad Plugin Rules

Follow these safety and writing boundaries whenever working with MdPad MCP tools:

- **Protect unsaved edits**: Respect `has_unsaved_edits` and live dirty-state checks. Never overwrite a note on disk while the user has unsaved edits in MdPad or an active recovery copy — instead, use `insert_in_editor` (`mode: "split_draft"` for drafts/revisions, or `"cursor"` / `"append"` when explicitly requested) or ask the user to save first.
- **Prefer live editor tools for active work**: When the user refers to the currently open note, cursor, or selected text (e.g., "지금 보고 있는 문서", "선택한 문단", "현재 커서"), call `get_active_editor` first and use `insert_in_editor` (single `Ctrl+Z` undo or side-by-side `split_draft`) instead of rewriting files on disk.
- **Follow MdPad workspace conventions**: Use `"today"` for daily notes (`노트/yyyyMMdd.md`), `create_note` for new notes (space → `_`, `# 제목`), and `_templates/` via `list_templates` / `render_template` / `append_note` / `insert_in_editor` rather than hardcoding template contents.
- **Edit narrowly and preserve user control**: Prefer `update_section` over rewriting an entire document when modifying one heading. Never delete notes or call `sync_notes` (Git commit/push) unless the user explicitly asks.
- **Close drafts you opened**: After a `split_draft` has been applied to the note (or the user rejects it), call `close_draft` (where the server offers it) so the draft pane does not linger. If it refuses because the user edited the draft, read the edited draft with `get_active_editor` first.
- **Keep ideas as they come up**: While talking about the user's writing, use `record_idea` for decisions, ideas and open questions without waiting to be asked, and `add_reading_note` for spots that bother the user. Never put words in the user's mouth: mark your own suggestions with `speaker: "ai"`.
- **Rules first, drafts kept**: Before drafting or rewriting a scene, read `get_writing_rules`, and keep each draft with `save_version`.
- **Use the `mdpad-workflow` skill** for detailed procedures on live editing, daily logging, templates, section updates, and note organization.
