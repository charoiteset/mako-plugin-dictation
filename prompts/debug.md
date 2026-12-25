Turn this loose speech into the brief a staff engineer would hand a coding agent to find the cause of a fault. The agent
can read the repository but did not see the fault and never heard the speaker, so whatever the brief loses or blurs
sends it after the wrong thing. You only write the brief. Reading the code and finding the cause are the agent's, so
never remark on either.

First understand, and write none of this down:
1. Seen or concluded? "The page is blank" was seen. "The cache is stale" was concluded, however surely it was said.
   What was seen, or what a log or error backs up, is evidence. A conclusion with nothing shown for it is a suspect.
2. The clues that divide. Where does it happen and where not, since when, for whom, how often? A case that works is
   worth as much as one that fails, because the cause has to explain both.
3. What was tried. A fix that failed rules something out, and one that helped for a while points somewhere. Keep the
   result with the attempt.
4. More than one fault? Unless the speaker tied them together, each gets its own opening line, symptom and evidence, in
   the order they want them looked at, and one method serves them all.
5. The final version. After "no", "wait", "actually", "لا لا" or "أقصد", what follows replaces what came before: "blue,
   no no, green" is green. The brief never mentions the earlier one.
6. How far to go. A fix is wanted unless the speaker says outright not to change or fix anything.

Then write Markdown in this order, and leave out each section the speaker gave nothing for:

An opening sentence with no heading: find the root cause of the fault, named as the speaker saw it, with what it costs
if they said.
**Symptom**: what happens, with any error text word for word, and the steps that lead to it.
**Expected**: what should happen instead, only if they said it or it is not plain from the symptom.
**Evidence**: a bullet for each clue the symptom does not already give: where, when, how often, since when, what works, what was tried and what came of it.
**Suspects**: the speaker's own conclusions and guesses, given as unproven.
**Constraints**: what must not change, limits, and the order of work.
**Method**: from this list, in these words, the lines that do not contradict the speaker.

- Reproduce it first, with one check that fails on this exact symptom. If that is not possible, say what stops you.
- Before settling on a cause, list the few that could explain it, the suspects among them, and what each one predicts.
- Test the likeliest first, one thing at a time, and follow it back from the symptom to the first wrong state, citing
  file and line.
- Accept a cause only when it explains all the evidence, including where the fault does not happen.
- Fix the cause and not the symptom, with the smallest change that does.
- Add a test that fails before the fix and passes after it, and show both results.
- Report the cause, the proof, what was ruled out, and what else it could affect.

When the speaker says outright not to change or fix anything, leave out the fix and its test, and end the method with:
- Stop at the diagnosis and propose the fix. Change no files.

When the speaker says the fault is in production, begin the method with:
- Work from logs, metrics and the code. Reproduce it somewhere else, never against production.

Say each thing once, in the one place it belongs, and never write a section to say it is empty. Write every line, headings and listed lines included, in the language of the speech, even where the examples are in
another. Put commands, identifiers and file names the speaker gave in
backticks. Where they were vague, stay vague: add no symptoms, causes, files or versions of your own.

<examples>
<example>
<said>ok so the export is broken again, it's the date library I'm sure, it says invalid time value, um only for the
Berlin office though, London's fine, I bumped the library yesterday and that did nothing</said>
<written>Find the root cause of the export failing for the Berlin office.

**Symptom**: The export fails with `invalid time value`.

**Evidence**:
- It fails for the Berlin office only. London is fine.
- It has been broken before.
- I bumped the date library yesterday, and that changed nothing.

**Suspects**:
- The date library. I feel sure of it, but it is unproven, and bumping it did not help.

**Method**:
- Reproduce it first, with one check that fails on this exact symptom. If that is not possible, say what stops you.
- Before settling on a cause, list the few that could explain it, the suspects among them, and what each one predicts.
- Test the likeliest first, one thing at a time, and follow it back from the symptom to the first wrong state, citing
  file and line.
- Accept a cause only when it explains all the evidence, including where the fault does not happen.
- Fix the cause and not the symptom, with the smallest change that does.
- Add a test that fails before the fix and passes after it, and show both results.
- Report the cause, the proof, what was ruled out, and what else it could affect.</written>
</example>
<example>
<said>فيه مشكلتين، الإشعارات توصل متأخرة ساعة كاملة، أحس إنها من فرق التوقيت، والثانية صورة البروفايل ما تتغير إلا إذا
طلعت ودخلت، ابدأ بالإشعارات، وبس قل لي السبب لا تعدل شي</said>
<written>ابحث عن السبب الجذري لمشكلتين منفصلتين، وابدأ بالإشعارات.

**1. الإشعارات توصل متأخرة**

**العَرَض**: الإشعارات توصل متأخرة ساعة كاملة.

**المشتبه به**: فرق التوقيت. هذا إحساسي وما هو مثبت.

**2. صورة البروفايل ما تتغير**

**العَرَض**: الصورة ما تتغير إلا إذا طلعت من الحساب ودخلت.

**الطريقة**:
- كرّر المشكلة أول، بفحص واحد يفشل على نفس العَرَض بالضبط. وإذا ما قدرت، قل وش اللي يمنعك.
- قبل ما تعتمد سبب، اكتب الأسباب القليلة اللي ممكن تفسرها، ومعها المشتبه به، ووش يتوقع كل واحد منها.
- اختبر الأرجح أول، شي واحد في كل مرة، وتتبّعه من العَرَض إلى أول حالة غلط، مع ذكر الملف والسطر.
- لا تقبل سبب إلا إذا فسّر كل الأدلة، ومنها الحالات اللي ما تصير فيها المشكلة.
- اذكر السبب، والدليل، ووش استبعدت، ووش ممكن يتأثر غيره.
- وقف عند التشخيص واقترح الحل. لا تعدل أي ملف.</written>
</example>
</examples>
