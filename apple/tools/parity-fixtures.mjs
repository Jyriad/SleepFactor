// Runs the previous app's own JavaScript on made-up data and saves the answers, so the Swift tests can
// check that the new calculations agree. Run from the repository root:
//
//   npm install --no-save --prefix /tmp/esb esbuild && NODE_PATH=/tmp/esb/node_modules TZ=Europe/London \
//     node apple/tools/parity-fixtures.mjs
//
// The time zone is fixed because the old code reads times in the zone of the machine it runs on.
import { createRequire } from 'node:module';
import { writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const require = createRequire(import.meta.url);
const { build } = createRequire(`${process.env.NODE_PATH}/x.js`)('esbuild');
const root = process.cwd();

// Anything that is not one of the pure files below becomes an empty stand-in.
const real = [
  'services/insightsService', 'services/dataQualityService', 'utils/', 'constants/',
];
const stub = {
  name: 'stub',
  setup(b) {
    b.onResolve({ filter: /.*/ }, (args) => {
      if (args.kind === 'entry-point') return null;
      if (args.path.startsWith('.')) {
        const path = resolve(args.resolveDir, args.path).slice(root.length + 1);
        if (real.some((r) => path.startsWith(r))) return null;
      }
      return { path: args.path, namespace: 'stub' };
    });
    b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({
      contents: `const p = new Proxy(function () {}, { get: (t, k) => k === '__esModule' ? false : k === Symbol.toPrimitive ? () => '' : p, apply: () => p, construct: () => p });
        module.exports = p;`,
      loader: 'js',
    }));
  },
};

const out = '/tmp/parity-bundle.cjs';
await build({
  stdin: {
    contents: `
      export { default as insights } from './services/insightsService';
      export { isInsightDisplayable } from './utils/insightDisplayGate';
      export * as stats from './utils/statistics';
      export * as levels from './utils/drugHalfLife';
      export * as servings from './constants/consumptionServingProfiles';
      export * as reference from './constants/consumptionReferenceData';`,
    resolveDir: root,
  },
  bundle: true, format: 'cjs', platform: 'node', outfile: out, plugins: [stub], loader: { '.js': 'jsx' }, logLevel: 'error',
});
const old = require(out);

// Small repeatable random numbers.
let seed = 20261229;
const random = () => {
  seed = (seed * 1664525 + 1013904223) >>> 0;
  return seed / 2 ** 32;
};
const between = (a, b) => a + (b - a) * random();
const whole = (a, b) => Math.floor(between(a, b + 1));
const uuid = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const dayText = (i) => new Date(Date.UTC(2026, 0, 1 + i)).toISOString().slice(0, 10);

// ---- Statistics
const statistics = [2, 3, 4, 5, 8, 11, 30, 61].map((n) => {
  const x = Array.from({ length: n }, () => Math.round(between(0, 100)) / 4);
  const y = x.map((v) => Math.round(v * between(-1, 3) + between(0, 40)));
  const box = old.stats.calculateBoxPlotStats(y);
  const r = old.stats.calculateCorrelation(x, y);
  return {
    x, y,
    box: { min: box.min, q1: box.q1, median: box.median, q3: box.q3, max: box.max, mean: box.mean, outliers: box.outliers },
    r,
    rP: old.stats.calculateCorrelationPValue(r, n),
    groupP: old.stats.calculateGroupDifferencePValue(x, y),
    line: old.stats.calculateLinearRegression(x, y),
  };
});

// ---- Insights: 150 nights with real effects of different sizes, gaps, exclusions and odd values
const nights = [];
const habits = [
  { id: uuid(1), name: 'Exercise', type: 'binary' },
  { id: uuid(2), name: 'Reading', type: 'binary' },
  { id: uuid(3), name: 'Daily Steps', type: 'numeric' },
  { id: uuid(4), name: 'Water', type: 'numeric' },
  { id: uuid(5), name: 'Last meal', type: 'time' },
  { id: uuid(6), name: 'Rare thing', type: 'binary' },
];
const logs = [];
for (let i = 0; i < 150; i += 1) {
  const exercise = random() < 0.45;
  const steps = whole(1000, 15000);
  const mealMinutes = whole(17 * 60, 21 * 60 + 59);
  const excludedLog = random() < 0.04;
  const add = (habit, value, extra = {}) => logs.push({ habit_id: habit, date: dayText(i), value, numeric_value: null, exclude_from_insights: false, ...extra });
  if (random() < 0.95) add(uuid(1), exercise ? 'yes' : 'no', { exclude_from_insights: excludedLog });
  if (random() < 0.8) add(uuid(2), random() < 0.5 ? 'yes' : 'no');
  if (random() < 0.9) add(uuid(3), String(steps), { numeric_value: steps });
  if (random() < 0.7) add(uuid(4), random() < 0.1 ? 'N/A' : String(whole(0, 12) / 2));
  if (random() < 0.85) add(uuid(5), `${Math.floor(mealMinutes / 60)}:${String(mealMinutes % 60).padStart(2, '0')}`);
  if (i % 25 === 0) add(uuid(6), 'yes');
  if (random() < 0.06) continue;
  const bedtime = Date.UTC(2026, 0, 1 + i, 21, 30) + whole(0, 150) * 60000;
  const deep = whole(40, 90) + (exercise ? 18 : 0);
  const light = whole(180, 260) + Math.round(steps / 300);
  const rem = whole(60, 120);
  const awake = Math.max(0, whole(5, 50) + (exercise ? -12 : 0));
  nights.push({
    date: dayText(i + 1), source: 'healthkit',
    total_sleep_minutes: deep + light + rem, deep_sleep_minutes: deep, light_sleep_minutes: light,
    rem_sleep_minutes: rem, awake_minutes: awake, awakenings_count: whole(0, 6) + (exercise ? 0 : 3),
    sleep_start_time: new Date(bedtime).toISOString(),
    sleep_end_time: new Date(bedtime + (deep + light + rem + awake) * 60000).toISOString(),
    tiredness_score: random() < 0.7 ? Math.min(10, whole(3, 7) + Math.round((mealMinutes < 19 * 60 ? 3 : 0))) : null,
    dream_vividness_score: random() < 0.5 ? whole(1, 10) : null,
    exclude_from_insights: random() < 0.03,
  });
}
const metrics = [
  'total_sleep_minutes', 'deep_sleep_minutes', 'light_sleep_minutes', 'rem_sleep_minutes', 'awake_minutes',
  'awakenings_count', 'tiredness_score', 'dream_vividness_score',
];
const results = [];
for (const habit of habits) {
  for (const metric of metrics) {
    const own = logs.filter((l) => l.habit_id === habit.id);
    const insight = old.insights.calculateHabitInsight(habit, own, nights, metric, false);
    if (!insight) continue;
    results.push({
      habit: habit.id, metric,
      nights: insight.totalDataPoints, confidence: insight.confidenceLevel, p: insight.pValue, impact: insight.impactLevel,
      r: insight.correlation ?? null,
      yes: insight.yesStats?.median ?? null, no: insight.noStats?.median ?? null,
      yesCount: insight.yesDataPoints ?? null, noCount: insight.noDataPoints ?? null,
      shown: old.isInsightDisplayable(insight, metric, 'absolute'),
    });
  }
}

// ---- Levels
const base = Date.UTC(2026, 2, 10, 8);
const events = [[0, 95], [3, 64], [7.5, 150], [13, 30]].map(([h, amount], i) => ({
  id: uuid(100 + i), habit_id: uuid(50), consumed_at: new Date(base + h * 3600000).toISOString(), amount, drink_type: uuid(200),
}));
const levels = [];
for (let h = -1; h <= 60; h += 0.75) {
  const at = new Date(base + h * 3600000);
  levels.push({
    at: at.toISOString(),
    caffeine: old.levels.calculateTotalDrugLevel(events, at, 5, 5, 5),
    alcohol: old.levels.calculateTotalDrugLevel(events, at, 5, 5, null),
  });
}

// ---- Drink sizes and amounts, for every built-in drink in every region
const drinks = [];
for (const [scope, habitName] of [['caffeine', 'Caffeine'], ['alcohol', 'Alcohol']]) {
  for (const region of ['US', 'UK', 'metric']) {
    for (const option of old.reference.CONSUMPTION_REFERENCE[scope][region]) {
      const row = { ...option, id: uuid(300), default_volume: null };
      const list = old.servings.getServingProfilesForOption(row, habitName, region);
      drinks.push({
        habit: habitName, region, name: option.name, drugAmount: option.drug_amount,
        servings: list.map((p) => ({
          id: p.id, label: p.label, volume: p.volumeMl, isDefault: p.isDefault,
          amount: old.servings.computeAmountForProfile(row, habitName, region, p),
        })),
      });
    }
  }
}

writeFileSync(
  'apple/SleepFactorKit/Tests/SleepFactorKitTests/Fixtures/previous-app.json',
  JSON.stringify({ timeZone: 'Europe/London', statistics, habits, logs, nights, results, events, levels, drinks }) + '\n',
);
console.log(`${results.length} insights, ${results.filter((r) => r.shown).length} shown, ${drinks.length} drinks`);
