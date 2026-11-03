// 앱에 넣어 둔 변환기(Resources/preview.js)가 spec/preview/render.json의 HTML을 그대로 내는지 본다.
// Windows의 tests/logic도 같은 사례로 PreviewHtml을 확인하므로, 둘 다 통과하면 두 앱의 미리보기가 같다.
// 줄바꿈 문자(\r)와 앞뒤 공백만 맞추고 data-line까지 비교한다.
import { readFileSync } from "node:fs";
import vm from "node:vm";

const here = new URL(".", import.meta.url);
const context = vm.createContext({});
vm.runInContext(readFileSync(new URL("../Sources/MdPad/Resources/preview.js", here), "utf8"), context);
const cases = JSON.parse(readFileSync(new URL("../../spec/preview/render.json", here), "utf8"));

let failed = 0;
for (const { name, markdown, html } of cases) {
  const actual = context.mdpadMarkdown(markdown).replace(/\r/g, "").trim();
  if (actual === html) continue;
  failed++;
  console.log(`FAIL  ${name}\n  expected: ${html}\n  actual:   ${actual}`);
}
console.log(`${cases.length - failed} passed, ${failed} failed`);
process.exitCode = failed ? 1 : 0;
