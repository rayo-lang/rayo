---
name: code-comments
description: Use when writing or reviewing names, API documentation, inline comments and error messages.
---

# Code comments

## Names and documentation

- Spell names out. When a value could refer to several things, name the one it describes.
- Name a function for the work it performs. Use verbs for traversals, conversions and operations that can fail.
- Document public APIs. Describe each type's purpose and the information it holds.
- Document a function from the caller's perspective. Mention effects, failure conditions or constraints the signature leaves unclear.
- For a private function whose name and signature tell the whole story, omit the doc comment.
- Explain a case or parameter when its meaning, units or valid values would otherwise be ambiguous.

## Inline comments

- Try a clearer name, condition or type first.
- Follow `code-style` for section boundaries. Start each section comment with what the code does in the normal flow.
- Mention an edge case only where the code handles it and the reader needs the explanation.
- Update or remove stale comments wherever you change code.

## Wording

- Use ordinary words and complete sentences. Keep precise technical terms when they help the reader.
- Identify the inputs a comment refers to and explain where implicit inputs come from.
- Aim for one line and use at most two short sentences per comment. Put a necessary example in a separate code block.
- State what happens in the present tense and give the reason a reader needs to change the code safely.
- Describe what went wrong in terms of the requested operation. Include implementation details only when they help the user act.
- When the fix is unclear, explain the cause or suggest a remedy.
