const test = require("node:test");
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const vm = require("node:vm");

const popup = readFileSync(join(__dirname, "../../ChromeExtension/PaperReaderConnector/popup.js"), "utf8");

function mount() {
  const calls = [];
  const nodes = new Map();
  const handlers = {};
  const document = {
    addEventListener(type, fn) { handlers[type] = fn; },
    getElementById(id) {
      if (!nodes.has(id)) nodes.set(id, makeNode());
      return nodes.get(id);
    },
    createElement() { return makeNode(); }
  };
  function makeNode() {
    const listeners = {};
    return {
      children: [], value: "", textContent: "", disabled: false, hidden: false,
      classList: { add() {}, toggle() {} }, style: { setProperty() {} },
      addEventListener(type, fn) { listeners[type] = fn; },
      appendChild(node) { this.children.push(node); },
      querySelectorAll() { return this.children; },
      scrollIntoView() {}, setAttribute() {},
      focus() { document.activeElement = this; },
      click() { if (!this.disabled) return listeners.click?.(); },
      enter(composing = false) {
        this.focus();
        const event = {
          key: "Enter", isComposing: composing, target: this,
          preventDefault() { this.defaultPrevented = true; },
          stopPropagation() { this.stopped = true; }
        };
        listeners.keydown?.(event);
        if (!event.stopped) handlers.keydown(event);
      }
    };
  }
  const context = vm.createContext({
    document, URL,
    fetch: async (url, options) => {
      calls.push({ url, options });
      return { ok: true, status: 200, json: async () => ({ ok: true, folders: [] }) };
    }
  });
  const run = code => vm.runInContext(code, context);
  run(popup);
  run("bindEvents(); isConnected = true; currentCandidate = { pdfURL: 'https://example.invalid/paper.pdf' }; syncControls()");
  return { run, calls, context, node: id => document.getElementById(id) };
}

test("port and folder Return must not also save a paper", async () => {
  const { node, calls, run } = mount();
  node("port-input").value = "23192";
  node("port-input").enter();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(calls.filter(c => c.options?.method === "POST").length, 0);
  run("isPickerOpen = true; visibleOptions = [{id:'chosen'}]; activeIndex = 0");
  node("folder-search").enter(true);
  assert.equal(run("isPickerOpen"), true);
  node("folder-search").enter();
  assert.equal(run("selectedFolderID"), "chosen");
  assert.equal(calls.filter(c => c.options?.method === "POST").length, 0);
});

test("ports require an integer; missing save confirmation cannot appear as success", async () => {
  const { node, run } = mount();
  for (const input of ["1234.5", "23192x", "1024e1", "65536", "100"]) {
    assert.equal(run("validatePort(" + JSON.stringify(input) + ")"), null);
  }
  assert.equal(run("validatePort(' 23192 ')"), 23192);
  await node("save-button").click();
  assert.notEqual(node("save-button").textContent, "已保存");
  assert.match(node("message").textContent, /失败|未确认/);
});

test("late connection responses cannot replace the active port or its folders", async () => {
  const { run, node, context } = mount();
  let finish;
  const delayed = new Promise(resolve => { finish = resolve; });
  context.fetch = async url => {
    if (url.includes(":23192/")) return delayed;
    return { ok: true, status: 200, json: async () => ({ ok: true, folders: [{id:"new", name:"2026"}], lastFolderID:"new" }) };
  };
  const initial = run("initializeConnector()");
  assert.equal(node("save-button").disabled, true);
  node("port-input").value = "25000";
  await run("applyPortFromInput()");
  finish({ ok: false, status: 503 });
  await initial;
  assert.equal(run("selectedFolderID"), "new");
  assert.equal(node("save-button").disabled, false);
  assert.match(node("status").textContent, /25000/);
});

test("a folder load failure cannot silently save to the library root", async () => {
  const { run, node, context } = mount();
  context.fetch = async url => url.endsWith("/ping")
    ? { ok: true, status: 200, json: async () => ({ ok: true }) }
    : { ok: false, status: 500, json: async () => ({ ok: false }) };
  await run("initializeConnector()");
  assert.equal(node("save-button").disabled, true);
  assert.match(node("status").textContent, /文件夹/);
});

test("saving and then moving uses the confirmed paper and original folder", async () => {
  const { run, node, context } = mount();
  let move;
  context.fetch = async (url, options) => {
    const data = { ok: true };
    if (url.endsWith("/folders")) {
      data.folders = [{ id: "first", name: "One" }, { id: "second", name: "Two" }];
      data.lastFolderID = "first";
    } else if (url.endsWith("/savePaper")) {
      assert.equal(JSON.parse(options.body).folderID, "first");
      data.paperID = "saved";
      data.folderID = "first";
    } else if (url.endsWith("/assignFolder")) {
      move = JSON.parse(options.body);
      data.paperID = move.paperID;
      data.folderID = move.targetFolderID;
    }
    return { ok: true, status: 200, json: async () => data };
  };
  await run("initializeConnector()");
  await node("save-button").click();
  assert.equal(node("save-button").textContent, "已保存");
  assert.equal(node("save-button").disabled, true);
  await run("handleFolderSelect('second')");
  assert.deepEqual(move, { paperID: "saved", previousFolderID: "first", targetFolderID: "second" });
  assert.equal(node("folder-trigger-label").textContent, "Two");
});
