import MarkdownIt from "markdown-it";
import abbr from "markdown-it-abbr";
import cjkFriendly from "markdown-it-cjk-friendly";
import footnote from "markdown-it-footnote";
import ins from "markdown-it-ins";
import mark from "markdown-it-mark";
import taskLists from "markdown-it-task-lists";
import { alertIcons } from "./alert-icons.js";
import deflist from "./deflist.js";

// Windows의 Markdig과 같은 HTML을 낸다. 문법은 GitHub에서도 보이는 것(HTML, 표, 체크박스, 취소선, 각주,
// 주소 자동 링크, 알림 블록)에 사용자가 고른 형광펜(==), 삽입(++), 정의 목록, 약어를 더한다.
// 두 앱이 같은 글을 같게 그리는지는 spec/preview/render.json의 사례로 확인한다(npm test).
// CJK 규칙이 없으면 문장부호로 끝난 강조 뒤에 조사가 붙을 때(**"인용"**을) 별표가 그대로 보인다.
const md = new MarkdownIt({ html: true, linkify: true, xhtmlOut: true })
  .use(cjkFriendly)
  .use(abbr)
  .use(deflist)
  .use(footnote)
  .use(ins)
  .use(mark)
  .use(taskLists)
  .use(alerts);

// Markdig은 http:// 같은 주소와 www.로 시작하는 주소만 링크로 만들고, 이메일 주소는 그대로 둔다.
md.linkify.set({ fuzzyEmail: false });
let wwwTail;
md.linkify.add("www.", {
  // http:// 주소와 같은 규칙으로 www. 뒤의 주소와 경로를 읽는다.
  validate(text, pos, self) {
    wwwTail ??= new RegExp(self.re.get_url_host_port().source + self.re.get_path().source, "iy");
    wwwTail.lastIndex = pos;
    return wwwTail.exec(text)?.[0].length ?? 0;
  },
  normalize(match) {
    match.url = "http://" + match.url;
  },
});
// mailto:로 쓴 주소도 Markdig처럼 이메일 주소만 보여 준다.
md.linkify.add("mailto:", {
  validate(text, pos, self) {
    const re = self.re.get_mailto_validator();
    re.lastIndex = pos;
    return re.exec(text)?.[0].length ?? 0;
  },
  normalize(match, self) {
    self.normalize(match);
    match.text = match.text.replace(/^mailto:/i, "");
  },
});

// Markdig에는 ^[글]처럼 그 자리에 쓰는 각주가 없다.
md.inline.ruler.disable("footnote_inline");

md.renderer.rules.s_open = () => "<del>";
md.renderer.rules.s_close = () => "</del>";

// 짝을 맞추고 남은 표시 글자(===글===에서 양쪽에 하나씩 남는 =)를 Markdig과 같은 자리에 둔다.
// 여는 쪽에도 남은 글자가 있으면, 닫는 쪽에 남은 글자는 닫는 태그 안쪽에 온다. markdown-it은 늘 바깥에 둔다.
// 남은 글자는 옆의 글과 한 토큰으로 합쳐져 있으므로, 닫는 태그 뒤 글의 앞머리와 여는 태그 앞 글의 꼬리를 본다.
const leftoverMarkers = { mark_close: "=", ins_close: "+", s_close: "~" };
md.core.ruler.after("inline", "markdig_leftovers", (state) => {
  for (const block of state.tokens) {
    const tokens = block.children;
    if (!tokens) continue;
    for (let i = 0; i < tokens.length; i++) {
      const marker = leftoverMarkers[tokens[i].type];
      if (!marker) continue;
      let last = i;
      while (tokens[last + 1]?.type === tokens[i].type) last++;
      const after = tokens[last + 1];
      const leftover = after?.type === "text" ? after.content.match(new RegExp(`^\\${marker}+`))?.[0] : undefined;

      // 바깥쪽 닫는 태그와 짝인 여는 태그를 찾는다.
      const openType = tokens[i].type.replace("_close", "_open");
      let open = last;
      for (let depth = 0; open >= 0; open--) {
        if (tokens[open].type === tokens[i].type) depth++;
        else if (tokens[open].type === openType && --depth === 0) break;
      }
      const before = tokens[open - 1];
      if (leftover && before?.type === "text" && before.content.endsWith(marker)) {
        after.content = after.content.slice(leftover.length);
        if (after.content === "") tokens.splice(last + 1, 1);
        const moved = new state.Token("text", "", 0);
        moved.content = leftover;
        tokens.splice(i, 0, moved);
        last++;
      }
      i = last;
    }
  }
});

// Markdig처럼 항목(li)과 설명(dd) 바로 뒤의 문단은 줄을 바꾸지 않고 붙여 쓴다.
for (const type of ["list_item_open", "dd_open"]) {
  md.renderer.rules[type] = (tokens, idx, options, env, self) => {
    const html = self.renderToken(tokens, idx, options);
    const next = tokens[idx + 1];
    return next?.type === "paragraph_open" && !next.hidden ? html.replace(/\n$/, "") : html;
  };
}

// 코드 블록의 언어 class를 Markdig처럼 data-line보다 앞에 둔다.
const fence = md.renderer.rules.fence;
md.renderer.rules.fence = (...args) => fence(...args).replace(/^<pre><code( data-line="\d+")( class="[^"]*")/, "<pre><code$2$1");

// 각주는 Markdig처럼 번호를 단다. 가리키는 곳(fnref)은 글 전체에서 나온 차례로, 각주(fn)는 처음 가리킨 차례로 센다.
md.core.ruler.push("footnote_numbers", (state) => {
  const order = (state.env.footnoteRefs = new Map());
  for (const token of state.tokens) {
    for (const child of token.children ?? []) {
      if (child.type === "footnote_ref") order.set(`${child.meta.id}:${child.meta.subId}`, order.size + 1);
    }
  }
});
const refNumber = (env, meta) => env.footnoteRefs.get(`${meta.id}:${meta.subId}`);
md.renderer.rules.footnote_ref = (tokens, idx, options, env) => {
  const { meta } = tokens[idx];
  return `<a id="fnref:${refNumber(env, meta)}" href="#fn:${meta.id + 1}" class="footnote-ref"><sup>${meta.id + 1}</sup></a>`;
};
md.renderer.rules.footnote_block_open = () => '<div class="footnotes">\n<hr />\n<ol>\n';
md.renderer.rules.footnote_block_close = () => "</ol>\n</div>\n";
md.renderer.rules.footnote_open = (tokens, idx) => `<li id="fn:${tokens[idx].meta.id + 1}">\n`;
md.renderer.rules.footnote_close = () => "</li>\n";
md.renderer.rules.footnote_anchor = (tokens, idx, options, env) =>
  `<a href="#fnref:${refNumber(env, tokens[idx].meta)}" class="footnote-back-ref">&#8617;</a>`;

// 체크박스와 표의 정렬을 Markdig과 같은 글로 적는다.
md.core.ruler.push("markdig_markup", (state) => {
  for (const token of state.tokens) {
    const align = token.attrGet("style")?.match(/^text-align:(\w+)$/);
    if (align) token.attrSet("style", `text-align: ${align[1]};`);
    for (const child of token.children ?? []) {
      if (child.type !== "html_inline" || !child.content.startsWith('<input class="task-list-item-checkbox"')) continue;
      const checked = child.content.includes(' checked=""') ? ' checked="checked"' : "";
      child.content = `<input disabled="disabled" type="checkbox"${checked} />`;
    }
  }
});

// 미리보기가 커서를 따라갈 수 있도록 블록마다 원본 줄 번호(0부터)를 data-line으로 남긴다.
// 표는 Windows처럼 표와 줄(tr)에만 단다.
md.core.ruler.push("data_line", (state) => {
  for (const token of state.tokens) {
    if (token.type === "thead_open" || token.type === "tbody_open") continue;
    if (token.map && token.nesting !== -1) token.attrSet("data-line", String(token.map[0]));
  }
});

globalThis.mdpadMarkdown = (text) => md.render(text);

// GitHub의 알림 블록(> [!NOTE]). Markdig처럼 문서 맨 바깥의 인용에서 첫 줄이 [!종류]뿐일 때만 알림이 된다.
// 모르는 종류도 알림 칸이 되지만 제목은 붙지 않는다.
function alerts(md) {
  const titles = { note: "Note", tip: "Tip", important: "Important", warning: "Warning", caution: "Caution" };
  md.core.ruler.after("block", "alerts", (state) => {
    const tokens = state.tokens;
    for (let i = 0; i < tokens.length; i++) {
      const open = tokens[i];
      const inline = tokens[i + 2];
      if (open.type !== "blockquote_open" || open.level !== 0 || tokens[i + 1]?.type !== "paragraph_open") continue;
      const marker = inline?.type === "inline" && /^\[!([A-Za-z]+)\][ \t]*(?:\n|$)/.exec(inline.content);
      if (!marker) continue;

      const kind = marker[1].toLowerCase();
      inline.content = inline.content.slice(marker[0].length);
      open.tag = "div";
      open.attrSet("class", `markdown-alert markdown-alert-${kind}`);
      tokens.find((token, j) => j > i && token.type === "blockquote_close" && token.level === 0).tag = "div";
      if (titles[kind]) {
        const title = new state.Token("html_block", "", 0);
        title.content = `<p class="markdown-alert-title">${alertIcons[kind]}${titles[kind]}</p>\n`;
        tokens.splice(i + 1, 0, title);
      }
    }
  });
}
