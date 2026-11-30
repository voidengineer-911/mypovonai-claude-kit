---
name: arabic-rtl-ui
description: Use when building or reviewing bilingual or right-to-left interfaces (Arabic first, but also Hebrew, Persian, Urdu) - letter-spacing and uppercase styles, clipped glyphs, line-height, mixed numbers and phone numbers, digit style, React Native row direction, per-locale fonts, language toggles with server rendering, and non-ASCII URL slugs.
---

# Arabic and RTL UI

Most RTL bugs are invisible in English-only testing: Latin text has few ascenders and no joining, so overflow checks, screenshots and unit tests pass. Every trap below was found by looking at real Arabic output. Where a rule is Arabic-specific (joined letterforms, vocalization marks, digit sets) it is marked; direction and bidi traps apply to any RTL language.

## Traps

1. **Letter-spacing breaks Arabic joining (Arabic-specific; any cursive script).**
   - Symptom: words render as disconnected isolated letters, buttons wrap to two lines; often misdiagnosed as a font problem.
   - Cause: non-zero `letter-spacing` (including utility classes such as Tailwind `tracking-[0.2em]`) stops the shaper from choosing connecting forms. Editorial "label" styles (small, uppercase, widely tracked) are the usual source. `uppercase` is a no-op in Arabic.
   - Fix: one global reset keyed on the language, not per component: `:lang(ar), :lang(ar) * { letter-spacing: normal !important; text-transform: none !important; }`. Key on `:lang(ar)` so Hebrew, which has its own rules, is unaffected. Where classes are built in code, use a locale-conditional class string with no tracking or uppercase for Arabic.
   - Verify: look at the rendered Arabic labels on every template; grep for tracking utilities that lack a locale branch.

2. **Tight line-height clips Arabic letters and dots.**
   - Symptom: tops of letters with dots or marks above are cut off, especially after a size change.
   - Cause: injected `font-size` with no `line-height` inherits a tight parent value (1.0-1.2), and line-clamped or overflow-hidden boxes are sized for Latin height. In React Native there is no cascade: omitting `lineHeight` next to `fontSize` derives about 1.2x, which clips Arabic every time.
   - Fix: pair every font-size override with a line-height of at least 1.5 (1.6-1.7 is safer); give clamped boxes extra height; in React Native always set `lineHeight` explicitly.
   - Verify: a lint-style test that scans style blocks naming an Arabic font and asserts line-height at least 1.5x font-size, with a "scanner found items" assertion so a broken regex cannot pass on an empty list. Per-screen checklists have the same blind spot as the code, so scan, do not sample.

3. **Gradient (clipped) text cuts off Arabic tails, hamzas and dots.**
   - Symptom: a word loses ink («تأكد» reads as «تاكد»); overflow checks pass.
   - Cause: `background-clip: text` with transparent color paints only inside the line box; Arabic glyphs extend beyond it.
   - Fix: add padding on the inline element (about `.22em .04em .38em`), `box-decoration-break: clone` (and the `-webkit-` prefixed form), headline line-height at least 1.7.
   - Verify: zoomed visual check on the gradient words; do not trust a geometry check.

4. **Mixed digits and symbols reorder inside an RTL paragraph.**
   - Symptom: `+1 555 010 4477` appears as `4477 010 555 1+`; prices, dates and version strings look scrambled.
   - Cause: the bidi algorithm splits neutral characters and digit runs and reorders the runs by surrounding direction.
   - Fix (pick by context): show one contiguous digit run with no plus or spaces (keep the full number in the `tel:` link); or wrap in `<bdi>`; or apply `unicode-bidi: isolate; direction: ltr; display: inline-block` where you cannot change markup.
   - Verify: render the Arabic locale and read phone, price and date strings against the source.

5. **Digit style is a per-audience decision and must be converted at display time only.**
   - Symptom: Eastern digits break dialer links, form posts or date inputs; or a client rejects the converted digits as inconsistent.
   - Cause: a global CSS or post-process transform leaks into values; and the digit set is a preference (some audiences want Western 0-9 everywhere; mixing styles is the real defect).
   - Fix: convert only visible text with a small helper (map 0-9 to Arabic-Indic), never `href`, `tel:`, vCard, form values, SQL, IDs or date inputs. Ask or read the audience's own material before choosing; if the other style is chosen later, convert stored text in bulk (`translate()` on the text columns) and note the style in the admin hint.
   - Verify: on the live page, `document.body.innerText.match(/[٠-٩٬]/g)` count is 0 for Western-only sites; links and inputs still contain Western digits.

6. **React Native `row-reverse` double-flips on a real RTL device.**
   - Symptom: layouts look correct in Expo Go and are inverted in a dev-client or store build; countdown "6:47:1" instead of "1:47:06".
   - Cause: with RTL mode applied by the app, the layout engine already mirrors the main axis, so plain `row` reads right-to-left and a hardcoded `row-reverse` reads left-to-right. Expo Go never applies the app-level RTL mode, so the literal looks right there.
   - Fix: one runtime-aware constant (`isRTL ? 'row' : 'row-reverse'`) used everywhere; content that must stay LTR (clock digits, IBAN, phone) gets `direction: 'ltr'` on its container with a comment. Beware a helper written with the branches reversed.
   - Verify: run on a real build, not Expo Go. Treat a fix verified on device as ground truth for the class: grep every literal `row-reverse` and compare code written after the last audit.

7. **Same pixel size is not the same visual size across scripts.**
   - Symptom: Arabic subtitles look small next to Latin; dense calligraphic display fonts look oversized.
   - Cause: Latin subtitles borrow weight from uppercase and tracking; Arabic has neither. Dense script fonts are visually larger per pixel.
   - Fix: bump Arabic subtitles by roughly 4-6 px, keep body equal, reduce dense display-script headlines by roughly 2-6 px; no uppercase or tracking in Arabic.
   - Verify: side-by-side EN/AR screenshots per breakpoint.

8. **Vocalization marks are part of formal and brand text.**
   - Symptom: a wordmark rendered as text (visible, alt text, screen-reader-only fallback) does not match the approved artwork.
   - Cause: brand artwork is usually vocalized (damma, sukun, fatha); everyday text omits marks, so a plain consonant string differs.
   - Fix: copy the exact marks from the brand guide; if artwork is hand-tuned, extract it as an image instead of approximating it with a font.
   - Verify: compare the rendered text with the guide at zoom.

9. **Per-locale fonts belong at the body level, not in every component.**
   - Symptom: a missed component renders Arabic in the Latin font.
   - Cause: font choice duplicated in component conditionals.
   - Fix: load both fonts as CSS variables and switch once: `html[lang="ar"] body { font-family: var(--font-arabic); }`, so every element follows the language attribute.
   - Verify: toggle the locale and inspect computed `font-family` on several unrelated elements.

10. **A client-only language toggle leaves server-rendered chrome in the default language.**
    - Symptom: after toggling, titles, breadcrumbs, meta, structured data and `<html lang dir>` stay in the default language; crawlers index everything as one locale.
    - Cause: the preference lives only in `localStorage`, which the server cannot read. A second variant: a data-attribute swap using `textContent` flattens any element that carries the attributes AND has child markup, so someone "fixed" it by disabling the toggle; and pages that show both languages at once look like a broken toggle.
    - Fix: persist the choice in a cookie read by the server layout, set `lang` and `dir` from it, reload after changing so server rendering re-runs. Put translation attributes only on leaf text nodes (or make the swap child-aware). Never replace a mis-marked element's bug by gutting the whole feature.
    - Verify: drive EN to AR to EN in a browser and assert `dir` flips, sample text changes both ways, child counts are unchanged and the preference survives a reload. Grepping HTML for a string matches either language, so source greps prove nothing.

11. **Non-ASCII slugs are decoded in one place and raw in another.**
    - Symptom: Arabic product or page URLs 404 while the title, canonical and image metadata are correct and the response status is 200 (a soft 404 that search engines index as broken). ASCII slugs never show it.
    - Cause: in Next.js the metadata function receives the decoded dynamic segment but the page component receives the raw percent-encoded one; encoding it again before an API call double-encodes.
    - Fix: an idempotent decode at every param read (skip when there is no `%`, catch malformed sequences and return the raw value), applied to every dynamic segment that reaches an API path, and decode shared keys once centrally.
    - Verify: request an encoded Arabic URL and check the body, not just the status; when a bug appears right after a change, check whether the change removed an accidental fallback that used to hide it.

## Pre-flight checklist

- [ ] Global `:lang(ar)` reset for letter-spacing and text-transform.
- [ ] Every size override carries a line-height of at least 1.5 (explicit `lineHeight` in React Native).
- [ ] Gradient text has padding and line-height 1.7 or more, checked by eye.
- [ ] Phone numbers, prices and dates isolated with one digit run, `<bdi>` or `unicode-bidi`.
- [ ] Digit conversion at display only; audience's digit style confirmed.
- [ ] No hardcoded `row-reverse`; checked on a real device build.
- [ ] Language preference stored in a cookie; server sets `lang` and `dir`.
- [ ] Round-trip toggle test passes; Arabic slugs resolve with a real body.
- [ ] Side-by-side EN/AR screenshots at phone width.
