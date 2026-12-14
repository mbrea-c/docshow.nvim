---
title: Markdown rendering showcase
tags: [markdown, ui-test]
references:
  - id: sample
    type: book
    title: Sample Handbook
    author: [{family: Rivera, given: Jamie}]
    issued: {date-parts: [[2024]]}
---

# Markdown rendering showcase

[Open the Markdown source](./showcase.md) ·
[Jump to LaTeX math](#latex-math)

This document exercises Markdown syntax and common extensions. Extension support
varies by renderer.

## Headings

### Heading level 3

#### Heading level 4

##### Heading level 5

###### Heading level 6

# Setext heading level 1

## Setext heading level 2

______________________________________________________________________

## Inline formatting and line breaks

Plain text, *italic*, _italic with underscores_, **bold**, __bold with
underscores__, ***bold italic***, **bold with _nested italic_**, and
~~strikethrough~~.

Inline code looks like `git status`. A code span can contain backticks, as in
`` Use `code` here. ``

Escaped punctuation includes \*literal asterisks\*, [literal brackets], # and
\$12.50.

HTML entities render as \<tag> & © ★. Unicode samples include café, café, 日本語,
العربية, and 🚀. The emoji shortcode is :rocket:.

Soft break on the following line within the same paragraph.

Hard break with two trailing spaces\
on the preceding line.

Hard break with a backslash\
on the preceding line.

## Lists and checkboxes

- First bullet
  - Nested bullet
    - Third-level bullet
- Second bullet

3. Starts at three
   1. Nested numbered item
   1. Second nested item
1. Continues at four

- A list item with multiple paragraphs.

  This paragraph belongs to the first item.

- The second item in the loose list.

### Task list

- [x] Completed task
- [ ] Open task
  - [x] Completed subtask
  - [ ] Open subtask

## Blockquotes and callouts

> Blockquote with **formatted text**.
>
> > Nested blockquote.
>
> - A list inside the quote.
> - Another quoted item.

> [!NOTE] A note with additional context.

> [!TIP] A tip with a keyboard shortcut, <kbd>Ctrl</kbd> + <kbd>K</kbd>.

> [!IMPORTANT] An important detail.

> [!WARNING] A warning example.

> [!CAUTION] A caution example.

## Links and images

[Inline link](https://example.com/ "Example link title"),
[full reference link][example], [collapsed reference], and [shortcut reference].

Angle-bracket autolinks include <https://example.com/> and <reader@example.com>.

Bare autolinks include https://example.com/ and reader@example.com.

![Placeholder graphic reading Markdown image](https://placehold.co/240x96/png?text=Markdown+image "Image title")

![Alt text for an intentionally missing image][missing-image]

## Tables

| Default              | Left            |    Center     |    Right |
| -------------------- | :-------------- | :-----------: | -------: |
| Plain text           | **Bold**        |    `code`     |       42 |
| Escaped pipe \| here | [Link][example] |  ~~Deleted~~  |    −3.14 |
| Empty cell →         |                 | `left\|right` | 1,234.50 |

## Code blocks

```javascript
function preview(title) {
  return { title, sample: "<tag> & text", ready: true };
}
```

```diff
- status: pending
+ status: ready
```

```
Plain text in a tilde fence.
A long unbroken value for testing overflow
abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789
```

An indented code block follows.

```
SELECT 'indented code';
```

````markdown
```text
A code fence displayed inside a longer fence.
```
````

## LaTeX math

Inline math fits into a sentence, as in $E = mc^2$ and
$\alpha_i = \sqrt{x_i^2 + y_i^2}$.

$$
\sum_{k=1}^{n} k = \frac{n(n+1)}{2}
$$

$$
\begin{aligned}
f(x) &= x^2 + 2x + 1 \\
     &= (x+1)^2
\end{aligned}
\qquad
A = \begin{bmatrix}1 & 2 \\ 3 & 4\end{bmatrix}
$$

The backslash-delimited inline sample is (\\theta = \\frac{\\pi}\{4}).

[ \\int_0^1 x^2,dx = \\frac\{1}\{3} ]

```math
\lim_{n\to\infty} \frac{1}{n} = 0
```

## Mermaid diagram

```mermaid
flowchart LR
    A[Open preview] --> B{Math enabled?}
    B -->|Yes| C[Render equation]
    B -->|No| D[Show source]
```

## HTML and collapsible content

Keyboard keys <kbd>Shift</kbd> + <kbd>Enter</kbd>, <mark>highlighted
text</mark>, H<sub>2</sub>O, and 2<sup>10</sup>.

An HTML line break<br>continues here.

<details>
<summary>Expand this section</summary>

Inside the disclosure are **formatted text** and a list.

- First hidden item
- Second hidden item

</details>

<!-- This comment is visible in the source. -->

## Footnotes and definition lists

The short note has one paragraph.[^short] The longer note has two.[^long] The
short note has a second reference here.[^short]

Renderer : Software that turns Markdown source into a preview.

Delimiter : A marker such as `*` or `$` that begins or ends a construct.

## Other extensions

Highlight syntax ==marked text==, subscript H~2~O, and superscript 2^10^.

Look for smart punctuation in "quoted text", pages 3--5, a pause --- like this,
and an ellipsis ...

A wiki link with an alias points to \[\[markdown-showcase#LaTeX math|the math
section\]\].

An abbreviation for UI and a citation [@sample, p. 12].

:::tip This callout uses a fenced directive. :::

### Heading with a custom ID {#sample-anchor}

[Jump to the custom heading](#sample-anchor)

[TOC]

______________________________________________________________________

\*\[UI\]: User interface

[^short]: A single-paragraph footnote.

[^long]: The first paragraph contains `inline code`.

    The second paragraph contains a [reference link][example].

[collapsed reference]: https://example.com/
[example]: https://example.com/ "Reference link title"
[missing-image]: ./missing-markdown-test-image.png
[shortcut reference]: https://example.com/
