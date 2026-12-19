// Offline aggregate evaluator. No names, identifiers, recaps or network calls.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

function validate(input, keys) {
  if (!input || typeof input !== 'object' || Array.isArray(input) ||
      Object.keys(input).length !== keys.length ||
      !keys.every(k => Number.isSafeInteger(input[k]) && input[k] >= 0)) {
    throw new Error('Expected the exact nonnegative integer fields for this stage');
  }
}
function requireCounts(ok) {
  if (!ok) throw new Error('Inconsistent counts');
}
function bounds(onTime, unknown, total) {
  requireCounts(total > 0 && onTime + unknown <= total);
  return [onTime / total, (onTime + unknown) / total];
}

export function evaluate(stage, data) {
  switch (stage) {
    case 'activation': {
      validate(data, ['approached','closed','activated','minutes']);
      const { approached, closed, activated, minutes } = data;
      requireCounts(activated <= closed && closed <= approached && approached <= 20);
      if (minutes > 180 || (minutes === 180 && approached < 20)) return 'stop-effort';
      if (approached < 20) return 'reach-incomplete';
      if (closed < 20) return 'pending';
      return activated >= 4 ? 'compare-reminders' : 'stop-version';
    }
    case 'usability': {
      validate(data, ['paired','faster','correctSolo','correctBaseline']);
      const {paired,faster,correctSolo,correctBaseline} = data;
      requireCounts(paired <= 20 && Math.max(faster,correctSolo,correctBaseline) <= paired);
      if (paired < 20) return 'pending';
      return faster >= 14 && correctSolo >= correctBaseline ? 'compare-field' : 'hold';
    }
    case 'field': {
      validate(data, ['soloOnTime','soloUnknown','soloDue','baseOnTime','baseUnknown','baseDue']);
      const solo = bounds(data.soloOnTime,data.soloUnknown,data.soloDue);
      const baseline = bounds(data.baseOnTime,data.baseUnknown,data.baseDue);
      return {solo, baseline, result: solo[0] > baseline[1] ? 'consider-paid-test' : 'inconclusive'};
    }
    case 'paid': {
      validate(data,['offered','days','buyers','kept','renewedActive','costCents','paidMonths','matured']);
      const {offered,days,buyers,kept,renewedActive,costCents,paidMonths,matured} = data;
      requireCounts(offered <= 100 && buyers <= offered && Math.max(kept,renewedActive,matured) <= buyers &&
        paidMonths >= kept + renewedActive && paidMonths <= kept + buyers);
      if (days > 30 || (days === 30 && offered < 100)) return 'reach-incomplete';
      if (offered < 100 || matured < buyers) return 'pending';
      return kept >= 10 && 5 * renewedActive >= 3 * buyers && costCents < 500 * paidMonths
        ? 'consider-further-study' : 'stop-offer';
    }
    default: throw new Error('Unknown stage');
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    console.log(JSON.stringify(evaluate(process.argv[2], JSON.parse(readFileSync(0, 'utf8')))));
  } catch {
    console.error('Invalid stage or aggregate input. See docs/SOLO_PILOT.md.');
    process.exitCode = 1;
  }
}
