// Turns test-results/results.json (Playwright JSON reporter) into a short Markdown summary:
// which screens changed and where to see the before/after images. Used by CI for the job summary
// and the pull request comment.
//   node tests/visual/summary.mjs <results.json> <artifact url>
import fs from 'node:fs';
import { stripVTControlCharacters } from 'node:util';

const [resultsPath = 'test-results/results.json', artifactUrl = ''] = process.argv.slice(2);

// Playwright project name (tests/visual/playwright.config.mjs) -> the 幅・配色 column.
const PROJECT_LABELS = {
  phone: '375px',
  tablet: '768px',
  laptop: '1024px',
  desktop: '1280px',
  'phone-dark': '375px ダーク',
  'desktop-dark': '1280px ダーク',
};

const rows = [];
let total = 0;
let report = null;
try {
  report = JSON.parse(fs.readFileSync(resultsPath, 'utf8'));
} catch {
  // No results: the run stopped before the tests (Redmine did not start, for example).
}

function walk(suite) {
  for (const spec of suite.specs || []) {
    for (const t of spec.tests || []) {
      if (t.projectName === 'setup') continue;
      total += 1;
      const result = t.results?.[t.results.length - 1];
      if (!result || result.status === 'passed' || result.status === 'skipped') continue;
      const message = stripVTControlCharacters(result.error?.message || result.errors?.[0]?.message || '');
      const missing = /A snapshot doesn't exist/.test(message);
      const changed = /Screenshot comparison failed|screenshot/i.test(message);
      const pixels = message.match(/(\d+) pixels \(ratio ([\d.]+)/);
      const detail = missing
        ? '基準画像がありません（update baselines で作成してください）'
        : changed
        ? (pixels ? `見た目が変わりました（${pixels[1]} px、${(Number(pixels[2]) * 100).toFixed(2)}%）` : '見た目が変わりました')
        : message.split('\n')[0].slice(0, 160);
      rows.push(`| ${spec.title} | ${PROJECT_LABELS[t.projectName] || t.projectName} | ${detail} |`);
    }
  }
  for (const child of suite.suites || []) walk(child);
}
for (const suite of report?.suites || []) walk(suite);

const lines = ['<!-- greenboard-visual -->', '### 表示崩れチェック（スクリーンショット比較）', ''];
if (!report) {
  lines.push('テストの結果がありません。ジョブのログを確認してください。');
} else if (rows.length === 0) {
  lines.push(`主要画面 ${total} 枚に見た目の変化はありません。`);
} else {
  lines.push(`主要画面 ${total} 枚のうち ${rows.length} 枚に変化がありました。`, '', '| 画面 | 幅・配色 | 内容 |', '|---|---|---|', ...rows, '');
  lines.push(
    artifactUrl
      ? `比較画像（基準・今回・差分）は [visual-report](${artifactUrl}) をダウンロードし、\`index.html\` を開くと確認できます。`
      : '比較画像（基準・今回・差分）はこの実行の成果物 visual-report にあります。',
    '',
    '意図した変更なら、Actions の「CI」を **Run workflow**（ブランチを選び、update baselines にチェック）で実行すると、基準画像を更新してこのブランチにコミットします。',
  );
}
process.stdout.write(lines.join('\n') + '\n');
