---
name: code-comments
description: Use when writing or reviewing names, API documentation, inline comments and error messages.
---

# Code comments

## Names and documentation

- Spell names out. Name a value for what it holds and a function for what it does.
- Reserve `validate` for an operation that checks a rule. Prefer `previousTokenLocation` when the position belongs to the previous token. Use verbs for traversals, conversions and operations that can fail.
- Document public APIs. Describe each type's purpose and the information it holds.
- Document a function from the caller's perspective. Mention effects, failure conditions or constraints the signature leaves unclear.
- For a private function whose name and signature tell the whole story, omit the doc comment.
- Explain a case or parameter when its meaning, units or valid values would otherwise be ambiguous. For a case carrying a type ID and a tag, explain which type the ID identifies and how the tag selects the case.

## Inline comments

- Try a clearer name, condition or type first.
- Follow `code-style` for section boundaries. Start each section comment with what the code does in the normal flow.
- Mention an edge case only where the code handles it and the reader needs the explanation.
- Update or remove stale comments wherever you change code.

## Wording

- Use ordinary words and complete sentences. Keep precise technical terms when they help the reader.
- Name the things a comment refers to before using words like “both” or “the other”. Explain where implicit inputs come from.
- Aim for one line and use at most two short sentences per comment. Put a necessary example in a separate code block.
- State what happens in the present tense and give the reason a reader needs to change the code safely.
- Tell the user what went wrong in plain language. Add a reason or remedy when the fix would otherwise be unclear.
- Describe the requested operation in diagnostics. Mention threads, allocation or internal names only when that detail helps the user act.
