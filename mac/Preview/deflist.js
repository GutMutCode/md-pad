// 정의 목록. Windows의 Markdig과 같은 규칙으로 읽는다. markdown-it-deflist와는 이렇게 다르다.
// - 문단의 줄마다 용어가 된다. 그 아래 줄이 ": 글"이나 "~ 글"이면 설명이다. 용어와 설명 사이에 빈 줄이 있어도 된다.
// - 설명 안에서 빈 줄 뒤에 이어 쓰려면 네 칸 들여 쓴다.
// - 설명에 블록이 둘 이상이거나, 빈 줄 뒤에 같은 용어의 설명이 또 오면 문단(<p>)으로 감싼다. 아니면 글만 둔다.
const depthKey = Symbol("mdpad.deflist.depth");

export default function deflist(md) {
  const isSpace = md.utils.isSpace;

  // 표시(: ~) 뒤에 공백과 글이 있는 줄인지. 들여쓰기는 보지 않는다.
  function isMarkerLine(state, line) {
    const start = state.bMarks[line] + state.tShift[line];
    const max = state.eMarks[line];
    const marker = state.src.charCodeAt(start);
    if (marker !== 0x3a /* : */ && marker !== 0x7e /* ~ */) return false;
    if (start + 1 >= max || !isSpace(state.src.charCodeAt(start + 1))) return false;
    return state.skipSpaces(start + 1) < max;
  }

  // 지금 목록 깊이에서 설명이 시작하는 줄인지.
  function startsDefinition(state, line) {
    const indent = state.sCount[line] - state.blkIndent;
    return indent >= 0 && indent < 4 && isMarkerLine(state, line);
  }

  // startLine부터 문단으로 읽힐 줄이 용어다. 그 아래(빈 줄은 건너뜀)에 설명이 오면 [용어가 끝난 줄, 설명 줄]을 돌려준다.
  function findTerms(state, startLine, endLine) {
    if (startsDefinition(state, startLine)) return null;
    const terminators = state.md.block.ruler.getRules("paragraph");
    let line = startLine + 1;
    for (; line < endLine && !state.isEmpty(line); line++) {
      if (startsDefinition(state, line)) return [line, line];
      if (state.sCount[line] - state.blkIndent > 3) continue;
      if (state.sCount[line] < state.blkIndent) return null;
      if (terminators.some((rule) => rule(state, line, endLine, true))) return null;
    }
    const termEnd = line;
    while (line < endLine && state.isEmpty(line)) line++;
    return line > termEnd && line < endLine && startsDefinition(state, line) ? [termEnd, line] : null;
  }

  // ddLine의 표시 뒤부터 설명을 읽고, 설명이 끝난 줄을 돌려준다.
  function parseDefinition(state, ddLine, endLine) {
    let pos = state.bMarks[ddLine] + state.tShift[ddLine] + 1;
    let offset = state.sCount[ddLine] + 1;
    for (; pos < state.eMarks[ddLine] && isSpace(state.src.charCodeAt(pos)); pos++) {
      offset += state.src.charCodeAt(pos) === 0x09 ? 4 - (offset % 4) : 1;
    }

    // 빈 줄 뒤에는 네 칸 들여 쓴 줄만 설명에 이어진다.
    let last = endLine;
    for (let line = ddLine + 1, blank = false; line < endLine; line++) {
      if (state.isEmpty(line)) {
        blank = true;
      } else if (blank && state.sCount[line] < state.blkIndent + 4) {
        last = line;
        break;
      } else {
        blank = false;
      }
    }

    const saved = [state.tight, state.blkIndent, state.tShift[ddLine], state.sCount[ddLine], state.parentType];
    state.blkIndent = state.sCount[ddLine] + 2;
    state.tShift[ddLine] = pos - state.bMarks[ddLine];
    state.sCount[ddLine] = offset;
    state.tight = true;
    state.parentType = "deflist";
    state.env[depthKey] = (state.env[depthKey] ?? 0) + 1;
    state.md.block.tokenize(state, ddLine, last);
    state.env[depthKey]--;
    [state.tight, state.blkIndent, state.tShift[ddLine], state.sCount[ddLine], state.parentType] = saved;
    return state.line;
  }

  // from부터 level 깊이에 있는 블록들.
  function blocksAt(state, from, level) {
    return state.tokens.slice(from).filter((token) => token.level === level && token.block && token.nesting >= 0);
  }

  function rule(state, startLine, endLine, silent) {
    // 설명 안의 문단은 다음 설명 표시에서 끝난다.
    if (silent) return Boolean(state.env[depthKey]) && state.sCount[startLine] < state.blkIndent && isMarkerLine(state, startLine);

    let found = findTerms(state, startLine, endLine);
    if (!found) return false;

    const dlOpen = state.push("dl_open", "dl", 1);
    dlOpen.map = [startLine, 0];
    let termLine = startLine;
    let line = startLine;
    for (;;) {
      let [termEnd, ddLine] = found;
      for (let term = termLine; term < termEnd; term++) {
        state.push("dt_open", "dt", 1).map = [term, term + 1];
        const inline = state.push("inline", "", 0);
        inline.map = [term, term + 1];
        inline.content = state.getLines(term, term + 1, state.blkIndent, false).trim();
        inline.children = [];
        state.push("dt_close", "dt", -1);
      }

      for (;;) {
        const ddIndex = state.tokens.length;
        const ddOpen = state.push("dd_open", "dd", 1);
        const end = parseDefinition(state, ddLine, endLine);
        ddOpen.map = [ddLine, end];
        let next = end;
        while (next < endLine && state.isEmpty(next)) next++;
        const moreDefinitions = next < endLine && startsDefinition(state, next);

        const blocks = blocksAt(state, ddIndex + 1, ddOpen.level + 1);
        // 설명을 읽으면서 뒤의 빈 줄도 지나왔으므로, 다음 설명 바로 앞 줄로 빈 줄을 본다.
        const loose = blocks.length > 1 || (moreDefinitions && state.isEmpty(next - 1));
        if (!loose && blocks[0]?.type === "paragraph_open") {
          const open = state.tokens.indexOf(blocks[0]);
          state.tokens[open].hidden = true;
          state.tokens[open + 2].hidden = true;
        }
        state.push("dd_close", "dd", -1);
        line = end;
        if (!moreDefinitions) break;
        ddLine = next;
      }

      // 빈 줄 뒤에 새 용어와 설명이 오면 같은 목록에 잇는다.
      let next = line;
      while (next < endLine && state.isEmpty(next)) next++;
      if (next >= endLine || state.sCount[next] - state.blkIndent < 0 || state.sCount[next] - state.blkIndent > 3) break;
      if (state.md.block.ruler.getRules("paragraph").some((other) => other(state, next, endLine, true))) break;
      found = findTerms(state, next, endLine);
      if (!found) break;
      termLine = next;
    }

    state.push("dl_close", "dl", -1);
    dlOpen.map[1] = line;
    state.line = line;
    return true;
  }

  md.block.ruler.before("paragraph", "deflist", rule, { alt: ["paragraph", "reference", "blockquote"] });
}
