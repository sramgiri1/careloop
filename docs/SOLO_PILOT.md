# Solo pilot · offline scoring

Planning tool only. No real participant data has been collected. Complete the device checks and incident readiness review before any live study. This program does not authorize enrollment, deployment, fees or outreach. Use one final aggregate row per stage. No participant-level fields, notes or contact details. Execute from the repo root.

```sh
node --test test/solo-pilot.test.mjs
echo '{"approached":20,"closed":20,"activated":4,"minutes":180}' | node scripts/solo-pilot.mjs activation
```

The example is synthetic. Each row must use exactly the integer fields below. The evaluator checks aggregate consistency, not source provenance or eligibility.

| Stage | Definitions | Decision |
| --- | --- | --- |
| activation | approached includes every eligible stranger approached through opt-in research outreach. closed includes each seven-day window that ended, including silence. activated counts those closed windows with a pre-call briefing open and confirmation of one detail used on that call. minutes is total founder effort rounded up. | Require 4 of 20 within 180 minutes. Never replace nonresponders. |
| usability | paired is the number assigned both matched scenarios, counterbalanced. faster counts quicker briefing completions. correctSolo and correctBaseline count correct person, action and deadline. Score missing or timeout as incorrect at 300 seconds. | Require at least 14 of 20 faster, no loss in accuracy. |
| field | For a completed four-week randomized comparison report soloDue, soloOnTime, soloUnknown and baseDue, baseOnTime, baseUnknown. Both groups use ordinary reminders, a matched manual log and weekly checks. Include every confirmed promise due, including missed extractions or deadlines before the next call. | Report lower and upper rates treating unknowns as late then on time. Hold if intervals overlap or touch. Analyze post-call opportunities separately. |
| paid | offered counts consecutive eligible users, including declines. days is duration of enrollment alone. Freeze counts after initial seven-day purchase windows. buyers includes all first purchases in those windows, kept excludes refunds. matured counts buyers observed through day 75. renewedActive counts explicit second purchases at $5 without refund and a second-month pre-call open. paidMonths counts all unrefunded paid months over the two periods. costCents includes generation, labor and fees including refunded transactions. | Require 100 offers within 30 days, 10 kept, 60% active renewals among all buyers and less than $5 delivery cost per retained month. |

A passing result supports the next study only. No individual record should be stored in Git or Actions logs.
