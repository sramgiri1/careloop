# Visual review

**Reviewed:** 2026-12-27 17:15 Eastern
**Baseline artifacts:** 18002254459 compact, 18002362909 standard, 18001994567 planner gallery
**Code revision reviewed:** `4db5c43`

## Baseline findings

- Today leaves a large unused area after Next Up and Help requests.
- Plan cards repeat receiver and owner on separate lines.
- People shows two large navigation cards above a Care Receivers section that already lists the same people.
- Week navigation stacks mode, receiver, and date controls.

## Changes after the baseline

- Today adds an open/overdue status strip so the first screen carries a summary.
- Task cards combine receiver and owner into one metadata line.
- People actions are side by side. The Care Receivers identifier remains for existing UI tests.

## December 28 follow-up · ebf9e0b

I reviewed [standard simulator captures on 096e458](https://github.com/sramgiri1/careloop/actions/runs/52287680914/artifacts/18045624510). In dark mode at maximum text size, the summary split “open” and “overdue” across several lines. Receiver chips ran off the right edge and the assignee line ended in an ellipsis. These observations precede the following changes.

- Today shows open, due-today and overdue counts together. These counts overlap. At accessibility sizes, the next task and Help requests precede the summary.
- People uses two shortcuts with visible titles and switches to a single column at larger text sizes.
- Plan uses a receiver menu at accessibility sizes, shorter date headings and expanded task metadata. Week day buttons still announce full dates.
- The metadata formatter has tests for missing and present names. Archived tasks no longer show a past-due warning.

Review the new [compact and standard galleries](https://github.com/sramgiri1/careloop/actions/runs/52290348089) when available. Test the receiver filter, task actions and People navigation with VoiceOver. A build pass alone cannot establish visual quality.
