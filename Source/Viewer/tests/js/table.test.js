// Tests for the Table mode page's row fetching and cache (resources/TableMode/table.js).
// Adapted from Tests/js/table.test.js of CSV Quick Look (MIT, see source/CSVCore/README.md).
// Run: node Source/Viewer/tests/js/table.test.js [path/to/table.js]
// The page runs against a stub DOM and a fake native side that answers row requests the way
// TableModeHost does: as JSON text, with at most `pageBytes` characters of rows per reply.
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

const script = fs.readFileSync(process.argv[2] || path.join(__dirname, '../../resources/TableMode/table.js'), 'utf8');
const VIEWPORT_PX = 400;

function makePage(opts) {
  const els = {};
  function el(id) {
    return {
      id, style: { setProperty() {} }, dataset: {}, textContent: '', innerHTML: '', value: '', disabled: false,
      clientHeight: VIEWPORT_PX, scrollTop: 0, scrollLeft: 0, scrollHeight: 0,
      classList: { add() {}, remove() {}, contains() { return false; } },
      addEventListener() {}, appendChild(c) { if (c.id) els[c.id] = c; }, remove() { delete els[this.id]; },
      focus() {}, blur() {}, select() {},
    };
  }
  const queue = []; // undelivered replies
  const requests = [];
  const cellRequests = [];
  const cssVars = {};
  let lastView = 0;
  const rowText = opts.rowText;
  const host = {
    postMessage(m) {
      return new Promise(resolve => {
        if (m.op === 'query') {
          if (opts.queryError) { resolve({ error: opts.queryError }); return; }
          resolve({ view: ++lastView, count: opts.total });
          return;
        }
        if (m.op === 'cell') { cellRequests.push(m); resolve({ text: 'full text of ' + m.row + ':' + m.column }); return; }
        if (m.op !== 'rows') { resolve(null); return; }
        requests.push({ start: m.start, count: m.count });
        let rows = [];
        if (!(opts.empty && opts.empty(m.start))) {
          let chars = 0;
          for (let i = m.start; i < Math.min(opts.total, m.start + m.count); i++) {
            const r = [String(i), rowText(i)].concat(opts.padding ? new Array(opts.padding).fill('') : []);
            chars += r[1].length;
            if (rows.length && chars > opts.pageBytes) break;
            rows.push(r);
          }
        }
        // `more` is what the page-based protocol before 6ab96d8's port used to ask for the rest.
        const more = rows.length > 0 && rows.length < Math.min(m.count, opts.total - m.start);
        const ids = m.view ? rows.map((_, k) => m.start + k) : undefined;
        const reply = () => resolve(JSON.stringify({ view: m.view, start: m.start, rows, more, ids }));
        reply.start = m.start;
        queue.push(reply);
      });
    },
  };
  const ctx = {
    console, Math, JSON, Number, String, Array, Set, Map, Object, setTimeout, clearTimeout,
    document: {
      documentElement: { style: { setProperty(k, v) { cssVars[k] = v; } } },
      getElementById: id => els[id] || (els[id] = el(id)),
      createElement: () => el(''),
      body: { classList: { add() {}, remove() {} }, style: { setProperty() {} }, appendChild(c) { if (c.id) els[c.id] = c; } },
      querySelectorAll: () => [],
    },
    requestAnimationFrame: f => f(),
  };
  ctx.window = { addEventListener() {}, webkit: { messageHandlers: { csv: host } } };
  vm.createContext(ctx);
  vm.runInContext(script, ctx);
  const first = [];
  let firstPageCut = false;
  for (let i = 0; i < Math.min(opts.total, opts.pageSize); i++) {
    first.push([String(i), rowText(i)]);
    if (first.length > 1 && first.reduce((n, r) => n + r[1].length, 0) > opts.pageBytes) { first.pop(); firstPageCut = true; break; }
  }
  ctx.csvInit({
    generation: 1, headers: ['n', 'text'], totalColumns: 2, pageSize: opts.pageSize,
    status: { rowCount: opts.total, fraction: 1, complete: true },
    firstPageCut, firstPageRowsKnown: opts.total, // used by the page-based protocol only
  }, first);
  const container = els['table-container'];
  const rowH = vm.runInContext('ROW_H', ctx);
  const visible = Math.ceil((VIEWPORT_PX - vm.runInContext('HEADER_H', ctx)) / rowH) + 1;
  return {
    ctx, els, requests, cellRequests, cssVars,
    // Delivers replies (all, or the first `n`) and lets the page react.
    // At most 2,000 replies per call, so that a page that keeps asking cannot hang the test.
    async deliver(n) {
      let k = n === undefined ? 2000 : n;
      while (queue.length && k-- > 0) { queue.shift()(); await new Promise(r => setImmediate(r)); }
    },
    // Delivers only replies to requests starting in [lo, hi), until none is left.
    async deliverRange(lo, hi) {
      for (let round = 0; round < 500; round++) {
        const k = queue.findIndex(f => f.start >= lo && f.start < hi);
        if (k < 0) return;
        queue.splice(k, 1)[0]();
        await new Promise(r => setImmediate(r));
      }
    },
    queued() { return queue.length; },
    async settle() { for (let i = 0; i < 20 && queue.length; i++) await this.deliver(); },
    scrollToRow(i) { container.scrollTop = i * rowH; ctx.render(); },
    row(i) { const r = ctx.getRow(i); return r && r.cells[0]; },
    // Cells kept for the current view's cached rows.
    cachedCells(n) { let c = 0; for (let i = 0; i < n; i++) { const r = ctx.getRow(i); if (r) c += r.cells.length; } return c; },
    cachedChars(n) { let c = 0; for (let i = 0; i < n; i++) { const r = ctx.getRow(i); if (r) c += r.cells[1].length; } return c; },
    windowRows() {
      const first = Math.floor(container.scrollTop / rowH);
      return [Math.max(0, first - 10), Math.min(opts.total, first + visible + 10)];
    },
  };
}

const tests = {
  // A jump into dense rows must not cache a whole page of them.
  async 'dense rows keep the cache within its limit'() {
    const dense = 'd'.repeat(2_000_000);
    const p = makePage({ total: 400, pageSize: 200, pageBytes: 4_000_000, rowText: i => (i < 20 ? 'short' : dense) });
    p.scrollToRow(150);
    await p.settle();
    const [lo, hi] = p.windowRows();
    for (let i = lo; i < hi; i++) assert.strictEqual(p.row(i), String(i), `row ${i} shown`);
    const onScreen = (hi - lo) * dense.length;
    const cached = p.cachedChars(400);
    assert.ok(cached <= 32_000_000 + onScreen, `cached ${cached} chars, limit ${32_000_000} + ${onScreen} on screen`);
  },

  // Scroll away while the rest of the window's rows are being fetched, let other rows evict what
  // was cached there, and come back before the reply arrives: the late reply must still lead to
  // the window being filled.
  async 'a late reply after eviction still fills the window'() {
    const dense = 'd'.repeat(1_000_000);
    const p = makePage({ total: 2000, pageSize: 50, pageBytes: 4_000_000, rowText: () => dense });
    p.scrollToRow(100);
    await p.deliver(p.queued()); // first replies only; requests for the rest stay unanswered
    assert.ok(p.queued() > 0, 'the rest of the window is being fetched');
    p.scrollToRow(1500);
    await p.deliverRange(1000, 2000); // fills the rows near 1500, evicting those near 100
    p.scrollToRow(100);
    await p.settle();
    const [lo, hi] = p.windowRows();
    for (let i = lo; i < hi; i++) assert.strictEqual(p.row(i), String(i), `row ${i} shown`);
  },

  // A reply with no rows must not be asked for again and again.
  async 'an empty reply is not repeated'() {
    const p = makePage({ total: 1000, pageSize: 50, pageBytes: 1e9, rowText: () => 'x', empty: s => s >= 500 });
    p.scrollToRow(600);
    await p.deliver(100);
    p.ctx.render();
    await p.deliver(100);
    const repeats = p.requests.filter(r => r.start >= 500).length;
    assert.ok(repeats <= 2, `${repeats} requests for rows that come back empty`);
  },

  // Scrolling up a row or two at a time must not ask for a row or two at a time.
  async 'scrolling up asks for whole pages'() {
    const p = makePage({ total: 100000, pageSize: 200, pageBytes: 1e9, rowText: () => 'x' });
    p.scrollToRow(50000);
    await p.settle();
    const before = p.requests.length;
    for (let r = 50000; r > 49000; r -= 2) { p.scrollToRow(r); await p.settle(); }
    const made = p.requests.length - before;
    assert.ok(made <= 12, `${made} requests to scroll up 1,000 rows`);
    for (let i = 48990; i < 49020; i++) assert.strictEqual(p.row(i), String(i));
  },

  // Empty cells padding wide rows count against the cache too.
  async 'padded wide rows keep the cache within its limit'() {
    const p = makePage({ total: 200000, pageSize: 200, pageBytes: 1e9, rowText: () => 'x', padding: 998 });
    for (let r = 0; r < 200000; r += 571) { p.scrollToRow(r); await p.settle(); }
    const cells = p.cachedCells(200000);
    assert.ok(cells <= 3_000_000, `${cells} cells cached`);
  },

  // Scrolling up into long rows fills the rows on screen first.
  async 'scrolling up into long rows shows them first'() {
    const dense = 'd'.repeat(1_000_000);
    const p = makePage({ total: 2000, pageSize: 200, pageBytes: 4_000_000, rowText: i => (i < 300 ? 'short' : dense) });
    p.scrollToRow(500);
    await p.settle();
    p.scrollToRow(488);
    let replies = 0;
    while (p.row(488) !== '488' && replies < 100) { await p.deliver(1); replies++; }
    // 12 rows of 1 MB are missing on screen and a reply holds 4 of them: 3 replies, plus one
    // for the rows above, fetched alongside.
    assert.ok(replies <= 4, `${replies} replies before row 488 appeared`);
  },

  // Rows of a filter view that was cleared are not kept.
  async 'replies for a cleared view are dropped'() {
    const dense = 'd'.repeat(1_000_000);
    const p = makePage({ total: 2000, pageSize: 50, pageBytes: 4_000_000, rowText: () => dense });
    p.ctx.setFilter('d'); // view 1 is shown and its rows requested (queries answer at once)
    await p.deliver(1); // a reply for view 0, requested before
    p.ctx.setFilter(''); // view 0 again
    await p.deliver(1); // the late reply for view 1
    let other = 0;
    for (const c of p.ctx.chunks || []) if (c.view === 1) other += c.rows.length;
    assert.strictEqual(other, 0, `${other} rows of the cleared view kept`);
  },

  async 'a tooltip asks for the whole of a cut cell'() {
    const p = makePage({ total: 10, pageSize: 50, pageBytes: 1e9, rowText: i => (i === 3 ? 'start of a long cell…' : 'short') });
    function hover(row, col) {
      const td = { title: '', cellIndex: col + 1, classList: { contains: () => false } };
      td.parentElement = { dataset: { row: String(row) } };
      td.closest = () => td;
      p.ctx.onCellHover({ target: td });
      return td;
    }
    const shortCell = hover(2, 1);
    assert.strictEqual(shortCell.title, 'short');
    const cut = hover(3, 1);
    await new Promise(r => setImmediate(r));
    assert.strictEqual(p.cellRequests.length, 1);
    assert.strictEqual(cut.title, 'full text of 3:1');
  },

  // Row numbers of a large file were cut off ("163…"); filtered views show file row numbers too.
  async 'the row-number column fits the largest row number'() {
    const small = makePage({ total: 900, pageSize: 50, pageBytes: 1e9, rowText: () => 'x' });
    assert.strictEqual(small.cssVars['--rownum-width'], '48px');
    const big = makePage({ total: 2_106_885, pageSize: 50, pageBytes: 1e9, rowText: () => 'x' });
    assert.ok(parseInt(big.cssVars['--rownum-width'], 10) >= 7 * 7 + 20, big.cssVars['--rownum-width']);
    big.ctx.setFilter('x'); // a view whose rows are numbered by their file rows
    await big.deliver();
    assert.ok(parseInt(big.cssVars['--rownum-width'], 10) >= 7 * 7 + 20, big.cssVars['--rownum-width']);
  },

  async 'rows arrive in order with long rows cut into several replies'() {
    const p = makePage({ total: 300, pageSize: 200, pageBytes: 3_000, rowText: i => 'y'.repeat(1000 + i) });
    for (let r = 0; r < 300; r += 20) { p.scrollToRow(r); await p.settle(); }
    for (let i = 270; i < 300; i++) assert.strictEqual(p.row(i), String(i));
  },

  async 'arrow and page keys step by logical rows on a 2.1M-row table'() {
    const p = makePage({ total: 2_100_000, pageSize: 200, pageBytes: 1e9, rowText: i => 'r' + i });
    // Simulate WebKit integer-pixel rounding on scrollTop.
    const container = p.els['table-container'];
    let rawScrollTop = 0;
    Object.defineProperty(container, 'scrollTop', {
      get() { return rawScrollTop; },
      set(v) { rawScrollTop = Math.max(0, Math.round(v)); },
    });
    const rowH = vm.runInContext('ROW_H', p.ctx);
    const headerH = vm.runInContext('HEADER_H', p.ctx);
    const pageRows = Math.floor((VIEWPORT_PX - headerH) / rowH) - 1;

    for (let step = 1; step <= 5; step++) {
      p.ctx.csvKey('down');
      assert.strictEqual(Math.round(vm.runInContext('logicalPos', p.ctx) / rowH), step);
      assert.strictEqual(vm.runInContext('shownRows.lo', p.ctx), step);
    }
    p.ctx.csvKey('pageDown');
    assert.strictEqual(Math.round(vm.runInContext('logicalPos', p.ctx) / rowH), 5 + pageRows);
    p.ctx.csvKey('up');
    assert.strictEqual(Math.round(vm.runInContext('logicalPos', p.ctx) / rowH), 4 + pageRows);
    p.ctx.csvKey('pageUp');
    assert.strictEqual(Math.round(vm.runInContext('logicalPos', p.ctx) / rowH), 4);
    p.ctx.csvKey('end');
    assert.strictEqual(vm.runInContext('shownRows.hi', p.ctx), 2_100_000);
    p.ctx.csvKey('home');
    assert.strictEqual(vm.runInContext('logicalPos', p.ctx), 0);
  },

  async 'query memory limit error is shown and preserves active view'() {
    const p = makePage({
      total: 100, pageSize: 50, pageBytes: 1e9, rowText: () => 'x',
      queryError: 'Too much data to sort within the memory limit. Narrow the filter and try again.',
    });
    p.ctx.sortBy(1);
    await new Promise(r => setImmediate(r));
    assert.strictEqual(p.els['truncation-notice'].style.display, 'block');
    assert.ok(p.els['truncation-notice'].textContent.includes('memory limit'));
    assert.strictEqual(vm.runInContext('viewId', p.ctx), 0);
    assert.strictEqual(vm.runInContext('sortColIndex', p.ctx), -1);
  },
};

(async () => {
  let failed = 0;
  for (const [name, fn] of Object.entries(tests)) {
    try { await fn(); console.log('ok   ', name); }
    catch (e) { failed++; console.log('FAIL ', name, '\n      ', e.message); }
  }
  process.exit(failed ? 1 : 0);
})();
