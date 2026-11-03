import MarkdownIt from "markdown-it";
import cjkFriendly from "markdown-it-cjk-friendly";
import footnote from "markdown-it-footnote";
import taskLists from "markdown-it-task-lists";

// Windows의 Markdig처럼 HTML, 표, 체크리스트, 각주를 쓴다.
// CJK 규칙이 없으면 문장부호로 끝난 강조 뒤에 조사가 붙을 때(**"인용"**을) 별표가 그대로 보인다.
const md = new MarkdownIt({ html: true, linkify: true }).use(cjkFriendly).use(footnote).use(taskLists);

// 미리보기가 커서를 따라갈 수 있도록 블록마다 원본 줄 번호(0부터)를 data-line으로 남긴다.
md.core.ruler.push("data_line", (state) => {
  for (const token of state.tokens) {
    if (token.map && token.nesting !== -1) token.attrSet("data-line", String(token.map[0]));
  }
});

globalThis.mdpadMarkdown = (text) => md.render(text);
