const byId = id => document.getElementById(id);
const states = ["next", "doing", "done"];
let tasks = [], token = "", cleared = new Set();
try { cleared = new Set(JSON.parse(localStorage.getItem(storageKey) || "[]")); } catch {}

function element(tag, label = "") {
  const node = document.createElement(tag);
  node.textContent = label;
  return node;
}

function changed(value) {
  const key = JSON.stringify(value);
  if (token === key) return false;
  token = key;
  return true;
}

function save() {
  try { localStorage.setItem(storageKey, JSON.stringify([...cleared])); } catch {}
  draw();
}

function draw() {
  const list = byId("list");
  const opened = new Set([...list.querySelectorAll("details[open]")].map(d => d.id));
  const focus = document.activeElement.closest("#list details")?.id;
  const focusedClear = document.activeElement.id === "clear";
  const visible = tasks.filter(([id,,,state]) => state !== 2 || !cleared.has(id));
  list.replaceChildren();
  for (const state of [1, 0, 2]) {
    const rows = visible.filter(row => row[3] === state);
    if (!rows.length) continue;
    const fold = state === 2 && rows.length > 8;
    const section = element("section"), bar = element(fold ? "summary" : "div"), ul = element("ul");
    section.dataset.state = states[state];
    const heading = element("h2", ["Next", "In progress", "Done"][state]);
    heading.append(element("span", " " + rows.length));
    bar.append(heading);
    if (fold) {
      const group = element("details");
      group.id = "completed";
      group.open = opened.has(group.id);
      group.append(bar, ul);
      section.className = "folded";
      section.append(group);
    } else {
      bar.className = "bar";
      section.append(bar, ul);
    }
    if (state === 2) {
      const clear = element("button", "Clear completed");
      clear.id = "clear";
      clear.onclick = () => {
        rows.forEach(([id]) => cleared.add(id));
        save();
        byId("restore").focus({preventScroll:true});
      };
      (fold ? section : bar).append(clear);
    }
    for (const [id, title, note,, owner] of rows) {
      const item = element("li"), task = element("details");
      task.id = "task-" + id;
      task.open = opened.has(task.id);
      const summary = element("summary");
      summary.append(element("span", title));
      if (owner) summary.append(element("small", owner));
      task.append(summary, element("p", note));
      item.append(task);
      ul.append(item);
    }
    list.append(section);
  }
  const remaining = tasks.filter(row => row[3] !== 2).length;
  if (!visible.length) list.append(element("p", "All caught up."));
  byId("status").textContent = remaining + (remaining === 1 ? " task left" : " tasks left");
  byId("restore").hidden = visible.length === tasks.length;
  if (focus) {
    const task = byId(focus);
    const folded = task?.parentElement.closest("details:not([open])");
    if (folded) folded.open = true;
    task?.querySelector("summary").focus({preventScroll: !folded});
  }
  if (focusedClear) byId("clear")?.focus({preventScroll:true});
}

function refresh() {
  if (document.hidden || byId("updates")) return;
  const script = element("script");
  script.id = "updates";
  script.src = feed + "?v=" + Date.now();
  script.onload = () => script.remove();
  script.onerror = () => {
    token = "";
    script.remove();
    byId("status").textContent = "Updates unavailable";
  };
  document.head.append(script);
}

function watch() {
  byId("restore").onclick = () => {
    tasks.forEach(([id]) => cleared.delete(id));
    save();
    if (byId("completed")) byId("completed").open = true;
    byId("clear")?.focus({preventScroll:true});
  };
  refresh();
  addEventListener("focus", refresh);
  document.addEventListener("visibilitychange", refresh);
  setInterval(refresh, 20000);
}
