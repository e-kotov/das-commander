'use strict';
// Adapted from table.js of CSV Quick Look (MIT, see source/CSVCore/README.md).

// The table shows rows from a "view": view 0 is the file in its own order; other views are
// filtered and/or sorted row lists built natively. Rows are fetched as they scroll into sight,
// as ranges of rows (each limited natively to a few MB of the file), and kept in a cache bounded
// by its total text. Every message carries the generation of the file it belongs to, so answers
// about a file that was replaced are dropped.

// ─── State ──────────────────────────────────────────────────────
var ROW_H = 24;              // px; must match CSS --row-height
var HEADER_H = 26;           // px; must match CSS --header-height
var BUFFER_ROWS = 10;        // rows rendered above and below the visible ones
var MAX_SCROLL_PX = 8000000; // stay well under WebKit's element height limit
var CACHE_CHARS = 32000000;  // characters kept in cached rows (about 64 MB), besides those on screen
var CACHE_RANGES = 400;      // cached row ranges, so that looking a row up stays quick
var MAX_TEXT = 300;          // characters drawn per cell; the tooltip shows the rest

var generation = 0;          // 0 = no file
var colCount = 0;
var totalCols = 0;           // columns in the file; only the first colCount are shown
var pageSize = 200;          // rows asked for at a time; fewer when rows are long
var fileRows = 0;            // data rows indexed so far (all of them once complete)
var indexComplete = false;
var indexFraction = 0;

var viewId = 0;              // 0 = file order
var viewCount = 0;           // rows in the current non-zero view
var sortColIndex = -1;
var sortAsc = true;
var appliedSortCol = -1;
var appliedSortAsc = true;
var filterText = '';
var queryBusy = '';          // '', 'Filtering…' or 'Sorting…'
var queryError = '';
var querySeq = 0;
var logicalPos = 0;          // unscaled top-of-viewport offset in logical pixels
var lastScrollTop = 0;       // last physical container.scrollTop written or synced

var chunks = [];             // cached row ranges: { view, start, rows, ids, chars, used }
var pending = [];            // requested row ranges: { view, start, end }
var emptyReplies = [];       // ranges that came back without rows: { view, start, end, fileRows }
var useClock = 0;
var shownRows = { lo: 0, hi: 0 }; // rows of the current view the last render showed; never evicted
var CELL_COST = 16;          // characters charged per stored cell, for the array slot it takes
var largestReply = 0;        // characters in the largest reply of rows, for tests
var shortReplies = 0;        // replies with fewer rows than asked for although more exist, for tests
var renderKey = '';
var rafPending = false;
var searchTimer = null;
var paintedReported = false;
var errorText = '';          // why the file cannot be shown; stays until another file is shown

var container = document.getElementById('table-container');
var searchInput = document.getElementById('search-input');

// ─── Entry points called natively ────────────────────────────────
// `rows` are the first rows, or null after the page was reloaded (it then fetches them).
function csvInit(cfg, rows) {
  // Text typed into the filter while the file was still opening belongs to this file.
  var typed = generation === 0 ? searchInput.value : '';
  csvClear();
  generation = cfg.generation;
  pageSize = cfg.pageSize;
  if (cfg.theme) csvApplyTheme(cfg.theme);
  if (cfg.error) {
    errorText = cfg.error;
    showMessage(errorText);
    return;
  }
  colCount = cfg.headers.length;
  totalCols = Math.max(colCount, cfg.totalColumns || 0);
  applyStatus(cfg.status);
  if (rows) storeChunk(0, 0, rows, null);
  buildHeader(cfg.headers);
  render();
  updateStatus();
  if (typed.trim()) setFilter(typed);
}

// Forgets the current file.
function csvClear() {
  generation = 0;
  colCount = 0;
  totalCols = 0;
  fileRows = 0;
  fitRowNumbers();
  indexComplete = false;
  indexFraction = 0;
  viewId = 0;
  viewCount = 0;
  sortColIndex = -1;
  sortAsc = true;
  appliedSortCol = -1;
  appliedSortAsc = true;
  filterText = '';
  queryBusy = '';
  queryError = '';
  querySeq++;
  logicalPos = 0;
  lastScrollTop = 0;
  chunks = [];
  pending = [];
  emptyReplies = [];
  shownRows = { lo: 0, hi: 0 };
  renderKey = '';
  paintedReported = false;
  errorText = '';
  clearTimeout(searchTimer);
  searchInput.value = '';
  document.getElementById('csv-thead').innerHTML = '';
  document.getElementById('csv-tbody').innerHTML = '';
  document.getElementById('top-spacer').style.height = '0px';
  document.getElementById('bottom-spacer').style.height = '0px';
  document.getElementById('status-text').textContent = '';
  document.getElementById('truncation-notice').style.display = 'none';
  container.scrollTop = 0;
  container.scrollLeft = 0;
  showMessage('');
}

function csvIndexProgress(status) {
  if (!generation) return;
  var before = rowCount();
  var wasComplete = indexComplete;
  applyStatus(status);
  if (viewId === 0 && (rowCount() !== before || indexComplete !== wasComplete)) render();
  updateStatus();
}

function csvApplyTheme(theme) {
  var body = document.body;
  body.classList.remove('theme-light', 'theme-dark');
  body.classList.add(theme.isDark ? 'theme-dark' : 'theme-light');
  if (theme.background) body.style.setProperty('--bg', theme.background);
  if (theme.text) body.style.setProperty('--text', theme.text);
  if (theme.selection) body.style.setProperty('--selection', theme.selection);
  if (theme.fontFamily) body.style.setProperty('--font-mono', '"' + theme.fontFamily + '", "SF Mono", Menlo, monospace');
  if (theme.fontSize) body.style.setProperty('--cell-font-size', theme.fontSize + 'px');
}

function scrollMetrics() {
  var n = rowCount();
  var fullHeight = n * ROW_H;
  var height = Math.min(fullHeight, MAX_SCROLL_PX);
  var viewport = Math.max(0, container.clientHeight - HEADER_H);
  var maxScroll = Math.max(0, height - viewport);
  var fullMax = Math.max(0, fullHeight - viewport);
  return { n: n, fullHeight: fullHeight, height: height, viewport: viewport, maxScroll: maxScroll, fullMax: fullMax };
}

function syncLogicalFromScrollTop(m) {
  var s = container.scrollTop;
  if (Math.abs(s - lastScrollTop) > 0.5) {
    logicalPos = (m.fullHeight > m.height && m.maxScroll > 0)
      ? Math.min(m.fullMax, s * m.fullMax / m.maxScroll)
      : Math.min(m.fullMax, s);
    lastScrollTop = s;
  } else {
    logicalPos = Math.max(0, Math.min(m.fullMax, logicalPos));
  }
}

function scrollToLogical(target) {
  var m = scrollMetrics();
  logicalPos = Math.max(0, Math.min(m.fullMax, target));
  var s = (m.fullHeight > m.height && m.fullMax > 0) ? (logicalPos * m.maxScroll / m.fullMax) : logicalPos;
  container.scrollTop = s;
  lastScrollTop = container.scrollTop;
  render();
}

// Keyboard scrolling, sent while the filter field does not have the focus.
// Moves in logical rows rather than physical scroll pixels, so Arrow and Page keys step accurately
// even when fullHeight exceeds MAX_SCROLL_PX.
function csvKey(key) {
  var m = scrollMetrics();
  syncLogicalFromScrollTop(m);
  var visibleRows = Math.max(1, Math.floor(m.viewport / ROW_H));
  var page = Math.max(ROW_H, (visibleRows - 1) * ROW_H);
  switch (key) {
    case 'up': scrollToLogical(logicalPos - ROW_H); return;
    case 'down': scrollToLogical(logicalPos + ROW_H); return;
    case 'left': container.scrollLeft -= 60; render(); return;
    case 'right': container.scrollLeft += 60; render(); return;
    case 'pageUp': scrollToLogical(logicalPos - page); return;
    case 'pageDown': scrollToLogical(logicalPos + page); return;
    case 'home': scrollToLogical(0); return;
    case 'end': scrollToLogical(m.fullMax); return;
  }
}

function csvFocusFilter() {
  searchInput.focus();
  searchInput.select();
}

function csvScrollTop() { return container.scrollTop; }

// Widens the row-number column to fit the largest row number (11 px tabular digits are about
// 7 px wide, plus padding). Filtered and sorted views show file row numbers, so the file's row
// count is the bound for them too.
var rowNumDigits = 0;
function fitRowNumbers() {
  var digits = String(Math.max(1, fileRows)).length;
  if (digits === rowNumDigits) return;
  rowNumDigits = digits;
  document.documentElement.style.setProperty('--rownum-width', Math.max(48, digits * 7 + 24) + 'px');
}

function applyStatus(status) {
  fileRows = status.rowCount;
  fitRowNumbers();
  indexComplete = status.complete;
  indexFraction = status.fraction;
}

function post(message) {
  message.generation = generation;
  return window.webkit.messageHandlers.csv.postMessage(message);
}

// ─── Row source ─────────────────────────────────────────────────
function rowCount() {
  return viewId === 0 ? fileRows : viewCount;
}

function chunkAt(view, i) {
  for (var k = 0; k < chunks.length; k++) {
    var c = chunks[k];
    if (c.view === view && i >= c.start && i < c.start + c.rows.length) return c;
  }
  return null;
}

function pendingAt(view, i) {
  for (var k = 0; k < pending.length; k++) {
    var p = pending[k];
    if (p.view === view && i >= p.start && i < p.end) return p;
  }
  return null;
}

// A range that came back empty is asked for again only once more rows are known.
function emptyAt(view, i) {
  emptyReplies = emptyReplies.filter(function(e) { return e.fileRows === fileRows; });
  for (var k = 0; k < emptyReplies.length; k++) {
    var e = emptyReplies[k];
    if (e.view === view && i >= e.start && i < e.end) return e;
  }
  return null;
}

function storeChunk(view, start, rows, ids) {
  if (!rows.length) return;
  chunks.push({ view: view, start: start, rows: rows, ids: ids, chars: rowCost(rows), used: ++useClock });
  evictChunks(shownRows.lo, shownRows.hi); // also for replies that arrive after the render
}

// What rows cost in the cache, in characters: their text, plus a charge for each cell kept.
// Empty cells padding a row to the column count are dropped first (they are drawn as empty anyway).
function rowCost(rows) {
  var n = 0;
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i];
    while (r.length && r[r.length - 1] === '') r.pop();
    n += r.length * CELL_COST;
    for (var j = 0; j < r.length; j++) n += r[j].length;
  }
  return n;
}

// The text of rows, in characters.
function rowChars(rows) {
  var n = 0;
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i];
    for (var j = 0; j < r.length; j++) n += r[j].length;
  }
  return n;
}

// Drops the least recently used ranges beyond the limits, except those overlapping the rows on
// screen (rows `lo` to `hi` of the current view).
function evictChunks(lo, hi) {
  var total = 0;
  chunks.forEach(function(c) { total += c.chars; });
  if (total <= CACHE_CHARS && chunks.length <= CACHE_RANGES) return;
  var order = chunks.slice().sort(function(a, b) { return a.used - b.used; });
  var drop = new Set();
  var count = chunks.length;
  for (var k = 0; k < order.length && (total > CACHE_CHARS || count > CACHE_RANGES); k++) {
    var c = order[k];
    if (c.view === viewId && c.start < hi && c.start + c.rows.length > lo) continue;
    drop.add(c);
    total -= c.chars;
    count--;
  }
  chunks = chunks.filter(function(c) { return !drop.has(c); });
}

// Characters in cached rows other than those overlapping the rows on screen, for tests.
function cachedCharsOutsideWindow() {
  var total = 0;
  chunks.forEach(function(c) {
    if (!(c.view === viewId && c.start < shownRows.hi && c.start + c.rows.length > shownRows.lo)) total += c.chars;
  });
  return total;
}

function cachedChars() {
  var total = 0;
  chunks.forEach(function(c) { total += c.chars; });
  return total;
}

// Returns { cells, number } for row `i` of the current view, or null if not loaded yet.
function getRow(i) {
  var c = chunkAt(viewId, i);
  if (!c) return null;
  var k = i - c.start;
  return { cells: c.rows[k], number: c.ids ? c.ids[k] + 1 : i + 1 };
}

// Asks for rows `start` to `end` of the current view. Fewer may come back (only the rows indexed
// so far, or as many long rows as fit the size limit); the next render asks for the rest if they
// are still needed. Every reply for the current view ends in a render.
function requestRows(start, end) {
  var req = { view: viewId, start: start, end: end };
  var gen = generation;
  pending.push(req);
  var knownRows = fileRows;
  post({ op: 'rows', view: req.view, start: start, count: end - start }).then(function(reply) {
    if (gen !== generation) return;
    pending = pending.filter(function(p) { return p !== req; });
    if (typeof reply === 'string') reply = JSON.parse(reply); // rows come as JSON text
    if (!reply || reply.stale) return;
    // Rows of a filtered or sorted view that is no longer shown are not kept.
    if (req.view !== viewId && req.view !== 0) return;
    var rows = reply.rows || [];
    largestReply = Math.max(largestReply, rowChars(rows));
    if (rows.length && rows.length < end - start && start + rows.length < rowCount()) shortReplies++;
    if (rows.length) storeChunk(req.view, start, rows, reply.ids || null);
    else emptyReplies.push({ view: req.view, start: start, end: end, fileRows: knownRows });
    if (req.view === viewId) render();
  }, function() {
    if (gen === generation) pending = pending.filter(function(p) { return p !== req; });
  });
}

// Requests the rows of the current view from `lo` to `hi` that are neither cached nor requested.
// Each request covers up to `pageSize` rows. A gap that ends at cached rows (as when scrolling up)
// is filled from further up, so that it is not asked for a few rows at a time.
function fetchMissing(lo, hi, n) {
  var missing = false;
  for (var i = lo; i < hi; ) {
    var c = chunkAt(viewId, i);
    if (c) { c.used = ++useClock; i = c.start + c.rows.length; continue; }
    missing = true;
    var p = pendingAt(viewId, i);
    if (p) { i = p.end; continue; }
    var e = emptyAt(viewId, i);
    if (e) { i = e.end; continue; }
    var end = i;
    while (end < n && end - i < pageSize && !chunkAt(viewId, end) && !pendingAt(viewId, end) && !emptyAt(viewId, end)) end++;
    // The rows needed now first: rows come back from the start of a range, and long rows can make
    // only a few come back.
    requestRows(i, end);
    if (end < n && end - i < pageSize) {
      // A short gap above cached rows (as when scrolling up): fetch the rows above it too, so that
      // scrolling on up does not ask for a row or two at a time.
      var above = i;
      while (above > 0 && end - above < pageSize && !chunkAt(viewId, above - 1) && !pendingAt(viewId, above - 1) &&
             !emptyAt(viewId, above - 1)) above--;
      if (above < i) requestRows(above, i);
    }
    i = end;
  }
  return missing;
}

// ─── Header ─────────────────────────────────────────────────────
function buildHeader(headers) {
  var thead = document.getElementById('csv-thead');
  var tr = document.createElement('tr');

  var th0 = document.createElement('th');
  th0.className = 'row-num-col';
  th0.textContent = '#';
  tr.appendChild(th0);

  headers.forEach(function(h, i) {
    var th = document.createElement('th');
    th.textContent = h || ('Column ' + (i + 1));
    th.title = h;
    th.dataset.col = i;
    th.addEventListener('click', function() { sortBy(i); });
    tr.appendChild(th);
  });

  thead.appendChild(tr);
}

function updateSortIndicators() {
  document.querySelectorAll('#csv-thead th').forEach(function(th) {
    th.classList.remove('sort-asc', 'sort-desc');
    if (th.dataset.col !== undefined && Number(th.dataset.col) === sortColIndex) {
      th.classList.add(sortAsc ? 'sort-asc' : 'sort-desc');
    }
  });
}

// ─── Virtual scroll ──────────────────────────────────────────────
// The scrollable height is capped at MAX_SCROLL_PX. Beyond that, scroll positions are
// mapped proportionally onto rows, so the last row can always be reached.
function scheduleRender() {
  if (rafPending) return;
  rafPending = true;
  requestAnimationFrame(function() { rafPending = false; render(); });
}

function render() {
  if (!generation || errorText) return;
  var m = scrollMetrics();
  var n = m.n;
  var height = m.height;
  var viewport = m.viewport;
  syncLogicalFromScrollTop(m);
  var s = container.scrollTop;
  var p = logicalPos;

  var first = Math.min(Math.floor(p / ROW_H), Math.max(0, n - 1));
  var sub = p - first * ROW_H;
  var visible = Math.ceil(viewport / ROW_H) + 1;
  var above = Math.min(BUFFER_ROWS, Math.floor(Math.max(0, s - sub) / ROW_H));
  var start = Math.max(0, first - above);
  var end = Math.min(n, first + visible + BUFFER_ROWS);

  var top = Math.max(0, s - sub - (first - start) * ROW_H);
  var bottom = Math.max(0, height - top - (end - start) * ROW_H);
  document.getElementById('top-spacer').style.height = top + 'px';
  document.getElementById('bottom-spacer').style.height = bottom + 'px';

  // Fetch any rows this window needs, and keep the cache within its limits.
  shownRows = { lo: start, hi: end };
  var missing = fetchMissing(start, end, n);
  evictChunks(start, end);

  // Before the early return below: the empty state can change without the rows changing
  // (e.g. when reading finishes and there are still no rows).
  showMessage(n === 0 && !queryBusy && (viewId !== 0 || indexComplete)
              ? (filterText.trim() ? 'No matching rows' : 'No rows') : '');

  var key = viewId + ':' + start + ':' + end + ':' + missing;
  if (key === renderKey && !missing) return;
  renderKey = key;

  var html = '';
  for (var i = start; i < end; i++) {
    var row = getRow(i);
    if (!row) {
      html += '<tr class="loading"><td class="row-num-col"></td>';
      for (var c = 0; c < colCount; c++) html += '<td></td>';
      html += '</tr>';
      continue;
    }
    html += '<tr data-row="' + i + '"><td class="row-num-col">' + row.number + '</td>';
    for (var j = 0; j < colCount; j++) {
      var cell = row.cells[j] || '';
      if (cell.length > MAX_TEXT) cell = cell.slice(0, MAX_TEXT) + '…';
      html += '<td>' + escapeHtml(cell) + '</td>';
    }
    html += '</tr>';
  }
  document.getElementById('csv-tbody').innerHTML = html;

  // Report once the first rows have been drawn: the second frame after they entered the page.
  // A hidden page draws no frames, so there it reports once the rows are laid out.
  if (!paintedReported && (n > 0 ? !missing : indexComplete)) {
    paintedReported = true;
    var gen = generation;
    if (document.visibilityState === 'hidden') {
      void container.offsetHeight;
      post({ op: 'painted', layoutOnly: true });
    } else {
      requestAnimationFrame(function() {
        requestAnimationFrame(function() {
          if (gen === generation) post({ op: 'painted' });
        });
      });
    }
  }
}

// Tooltips are set on demand so long cells are not copied into the DOM on every scroll.
function onCellHover(e) {
  var td = e.target.closest('td');
  if (!td || td.title || td.classList.contains('row-num-col')) return;
  var tr = td.parentElement;
  if (!tr.dataset.row) return;
  var i = Number(tr.dataset.row);
  var row = getRow(i);
  var col = td.cellIndex - 1;
  if (!row || col < 0 || !row.cells[col]) return;
  var text = row.cells[col];
  td.title = text;
  // Rows carry only the start of long cells; ask for the whole text.
  if (text.charAt(text.length - 1) !== '…') return;
  var view = viewId;
  var gen = generation;
  post({ op: 'cell', view: view, row: i, column: col }).then(function(reply) {
    if (typeof reply === 'string') reply = JSON.parse(reply);
    if (reply && typeof reply.text === 'string' && gen === generation && view === viewId &&
        tr.dataset.row === String(i))
      td.title = reply.text;
  }, function() {});
}

function showMessage(text) {
  var el = document.getElementById('message');
  el.textContent = text;
  el.style.display = text ? 'block' : 'none';
}

// ─── Sort / filter (run natively over the whole file) ────────────
function sortBy(colIndex) {
  if (!generation) return;
  if (sortColIndex === colIndex) {
    sortAsc = !sortAsc;
  } else {
    sortColIndex = colIndex;
    sortAsc = true;
  }
  updateSortIndicators();
  runQuery('Sorting…');
}

function onSearchInput(e) {
  clearTimeout(searchTimer);
  var q = e.target.value;
  searchTimer = setTimeout(function() { setFilter(q); }, 200);
}

function setFilter(query) {
  searchInput.value = query;
  if (!generation || query.trim() === filterText.trim()) return;
  filterText = query;
  runQuery('Filtering…');
}

function runQuery(label) {
  var seq = ++querySeq;
  queryBusy = label;
  queryError = '';
  updateStatus();
  post({ op: 'query', filter: filterText, sortColumn: sortColIndex, ascending: sortAsc }).then(function(reply) {
    if (seq !== querySeq || !reply || reply.cancelled || reply.stale) return;
    queryBusy = '';
    if (reply.error) {
      queryError = reply.error;
      sortColIndex = appliedSortCol;
      sortAsc = appliedSortAsc;
      updateSortIndicators();
      updateStatus();
      return;
    }
    queryError = '';
    appliedSortCol = sortColIndex;
    appliedSortAsc = sortAsc;
    viewId = reply.view;
    viewCount = reply.count || 0;
    renderKey = '';
    logicalPos = 0;
    container.scrollTop = 0;
    lastScrollTop = 0;
    render();
    updateStatus();
  }, function() {
    if (seq === querySeq) { queryBusy = ''; updateStatus(); }
  });
}

// ─── Status ──────────────────────────────────────────────────────
function updateStatus() {
  var el = document.getElementById('status-text');
  if (!generation || errorText) { el.textContent = ''; return; }
  var parts = [];
  if (queryBusy) {
    parts.push(queryBusy);
  } else if (viewId !== 0 && filterText.trim()) {
    parts.push(fmt(viewCount) + ' of ' + fmt(fileRows) + (indexComplete ? '' : '+') + ' rows');
  } else {
    parts.push(fmt(fileRows) + (indexComplete ? '' : '+') + ' row' + (fileRows !== 1 ? 's' : ''));
  }
  if (!indexComplete) parts.push('reading ' + Math.floor(indexFraction * 100) + '%');
  parts.push((totalCols > colCount ? fmt(colCount) + ' of ' : '') + fmt(totalCols) +
             ' column' + (totalCols !== 1 ? 's' : ''));
  el.textContent = parts.join(' · ');

  var notice = document.getElementById('truncation-notice');
  if (queryError) {
    notice.textContent = queryError;
    notice.style.display = 'block';
  } else if (totalCols > colCount) {
    notice.textContent = 'Showing first ' + fmt(colCount) + ' of ' + fmt(totalCols) + ' columns';
    notice.style.display = 'block';
  } else {
    notice.style.display = 'none';
  }
}

// ─── Utilities ───────────────────────────────────────────────────
function fmt(n) {
  return n.toLocaleString();
}

function escapeHtml(s) {
  if (!s) return '';
  return s
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// ─── Wiring, once per page ───────────────────────────────────────
container.addEventListener('scroll', scheduleRender, { passive: true });
window.addEventListener('resize', scheduleRender);
document.getElementById('csv-tbody').addEventListener('mouseover', onCellHover);
searchInput.addEventListener('input', onSearchInput);
searchInput.addEventListener('keydown', function(e) {
  if (e.key === 'Escape') {
    e.preventDefault();
    // Cancel a pending debounced search too, or it would bring the cleared text back.
    clearTimeout(searchTimer);
    // Also when the text was deleted but the filter not yet updated: clear the applied filter.
    if (searchInput.value || filterText.trim()) {
      searchInput.value = '';
      setFilter('');
    } else {
      searchInput.blur();
    }
  } else if (e.key === 'Enter' || e.key === 'ArrowDown') {
    e.preventDefault();
    searchInput.blur();
  }
});
searchInput.addEventListener('focus', function() {
  window.webkit.messageHandlers.csv.postMessage({ op: 'focus', value: true });
});
searchInput.addEventListener('blur', function() {
  window.webkit.messageHandlers.csv.postMessage({ op: 'focus', value: false });
});
