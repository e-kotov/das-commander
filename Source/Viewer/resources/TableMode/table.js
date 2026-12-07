'use strict';
// Adapted from table.js of CSV Quick Look (MIT, see source/CSVCore/README.md).

// The table shows rows from a "view": view 0 is the file in its own order; other views are
// filtered and/or sorted row lists built natively. Rows are fetched a page at a time as they
// scroll into sight and kept in a small cache. Every message carries the generation of the file
// it belongs to, so answers about a file that was replaced are dropped.

// ─── State ──────────────────────────────────────────────────────
var ROW_H = 24;              // px; must match CSS --row-height
var HEADER_H = 26;           // px; must match CSS --header-height
var BUFFER_ROWS = 10;        // rows rendered above and below the visible ones
var MAX_SCROLL_PX = 8000000; // stay well under WebKit's element height limit
var CACHE_PAGES = 40;
var CACHE_CHARS = 32000000;  // characters kept in cached pages (about 64 MB)
var MAX_TEXT = 300;          // characters drawn per cell; the tooltip shows the rest

var generation = 0;          // 0 = no file
var colCount = 0;
var totalCols = 0;           // columns in the file; only the first colCount are shown
var pageSize = 200;
var fileRows = 0;            // data rows indexed so far (all of them once complete)
var indexComplete = false;
var indexFraction = 0;

var viewId = 0;              // 0 = file order
var viewCount = 0;           // rows in the current non-zero view
var sortColIndex = -1;
var sortAsc = true;
var filterText = '';
var queryBusy = '';          // '', 'Filtering…' or 'Sorting…'
var querySeq = 0;

var cache = new Map();       // "view:page" -> { rows, ids, fetchedAt, partial, chars, retried }, least recently used first
var windowPages = { view: 0, first: 0, last: -1 }; // pages the rendered rows need; never evicted
var largestReply = 0;        // characters in the largest page of rows received, for tests
var inFlight = new Set();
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
  // Stored as fetched when it was read: rows indexed since then are fetched as the page needs them.
  if (rows) storePage(0, 0, rows, null, Math.min(fileRows, cfg.firstPageRowsKnown || 0), !!cfg.firstPageCut);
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
  indexComplete = false;
  indexFraction = 0;
  viewId = 0;
  viewCount = 0;
  sortColIndex = -1;
  sortAsc = true;
  filterText = '';
  queryBusy = '';
  querySeq++;
  cache.clear();
  windowPages = { view: 0, first: 0, last: -1 };
  inFlight.clear();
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

// Keyboard scrolling, sent while the filter field does not have the focus.
function csvKey(key) {
  var page = Math.max(ROW_H, container.clientHeight - HEADER_H - ROW_H);
  switch (key) {
    case 'up': container.scrollTop -= ROW_H; break;
    case 'down': container.scrollTop += ROW_H; break;
    case 'left': container.scrollLeft -= 60; break;
    case 'right': container.scrollLeft += 60; break;
    case 'pageUp': container.scrollTop -= page; break;
    case 'pageDown': container.scrollTop += page; break;
    case 'home': container.scrollTop = 0; break;
    case 'end': container.scrollTop = container.scrollHeight; break;
  }
  render();
}

function csvFocusFilter() {
  searchInput.focus();
  searchInput.select();
}

function csvScrollTop() { return container.scrollTop; }

function applyStatus(status) {
  fileRows = status.rowCount;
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

function cacheKey(view, page) { return view + ':' + page; }

// `partial`: the page was cut short because its rows are long; the rest is fetched when it is
// scrolled into sight.
function storePage(view, page, rows, ids, fetchedAt, partial, chars) {
  var key = cacheKey(view, page);
  var old = cache.get(key);
  cache.delete(key);
  if (chars === undefined) chars = pageChars(rows);
  cache.set(key, { rows: rows, ids: ids, fetchedAt: fetchedAt, partial: !!partial, chars: chars,
                   retried: !!(old && old.retried) });
  evictPages();
}

function pageChars(rows) {
  var n = 0;
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i];
    for (var j = 0; j < r.length; j++) n += r[j].length;
  }
  return n;
}

// Drops the least recently used pages beyond the page and character limits, except those the
// rendered rows need.
function evictPages() {
  var total = 0;
  cache.forEach(function(e) { total += e.chars; });
  var size = cache.size;
  var keys = Array.from(cache.keys());
  for (var i = 0; i < keys.length && (size > CACHE_PAGES || total > CACHE_CHARS); i++) {
    var parts = keys[i].split(':');
    var v = Number(parts[0]), p = Number(parts[1]);
    if (v === windowPages.view && p >= windowPages.first && p <= windowPages.last) continue;
    total -= cache.get(keys[i]).chars;
    cache.delete(keys[i]);
    size--;
  }
}

// Characters in cached pages other than those the rendered rows need.
function cachedCharsOutsideWindow() {
  var total = 0;
  cache.forEach(function(e, key) {
    var parts = key.split(':');
    var v = Number(parts[0]), p = Number(parts[1]);
    if (!(v === windowPages.view && p >= windowPages.first && p <= windowPages.last)) total += e.chars;
  });
  return total;
}

function cachedChars() {
  var total = 0;
  cache.forEach(function(e) { total += e.chars; });
  return total;
}

// Returns { cells, number } for row `i` of the current view, or null if not loaded yet.
function getRow(i) {
  var page = Math.floor(i / pageSize);
  var entry = cache.get(cacheKey(viewId, page));
  if (!entry) return null;
  var k = i - page * pageSize;
  if (k >= entry.rows.length) return null; // page fetched while the index was shorter
  return { cells: entry.rows[k], number: entry.ids ? entry.ids[k] + 1 : i + 1 };
}

function requestPage(page) {
  var view = viewId;
  var gen = generation;
  var key = cacheKey(view, page);
  if (inFlight.has(key)) return;
  inFlight.add(key);
  var knownRows = fileRows;
  // The rows of the page not cached yet: all of them, or the rest of a page cut short or fetched
  // while the index was shorter.
  var had = cache.get(key);
  var have = had ? had.rows.length : 0;
  post({ op: 'rows', view: view, start: page * pageSize + have, count: pageSize - have }).then(function(reply) {
    if (gen !== generation) return;
    inFlight.delete(key);
    if (typeof reply === 'string') reply = JSON.parse(reply); // pages come as JSON text
    if (!reply || reply.stale) return;
    var cur = cache.get(key);
    var rows = reply.rows, ids = reply.ids || null, chars;
    largestReply = Math.max(largestReply, pageChars(rows));
    if (have > 0) {
      // Only extend the rows this request continued from; otherwise the next render asks again.
      if (!cur || cur.rows.length !== have) return;
      chars = cur.chars + pageChars(rows);
      rows = cur.rows.concat(rows);
      ids = cur.ids && ids ? cur.ids.concat(ids) : null;
    }
    storePage(reply.view, page, rows, ids, knownRows, !!reply.more, chars);
    if (reply.view === viewId) render();
  }, function() {
    if (gen === generation) inFlight.delete(key);
  });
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
  var n = rowCount();
  var fullHeight = n * ROW_H;
  var height = Math.min(fullHeight, MAX_SCROLL_PX);
  var viewport = Math.max(0, container.clientHeight - HEADER_H);
  var s = container.scrollTop;

  // Position within the full (unscaled) table that is at the top of the viewport.
  var p = s;
  if (fullHeight > height) {
    var maxScroll = height - viewport;
    var fullMax = fullHeight - viewport;
    p = maxScroll > 0 ? Math.min(fullMax, s * fullMax / maxScroll) : 0;
  }
  var first = Math.min(Math.floor(p / ROW_H), Math.max(0, n - 1));
  var sub = p - first * ROW_H;
  var visible = Math.ceil(viewport / ROW_H) + 1;
  var start = Math.max(0, first - BUFFER_ROWS);
  var end = Math.min(n, first + visible + BUFFER_ROWS);

  var top = Math.max(0, s - sub - (first - start) * ROW_H);
  var bottom = Math.max(0, height - top - (end - start) * ROW_H);
  document.getElementById('top-spacer').style.height = top + 'px';
  document.getElementById('bottom-spacer').style.height = bottom + 'px';

  // Fetch any rows this window needs.
  var missing = false;
  windowPages = { view: viewId, first: Math.floor(start / pageSize),
                  last: Math.floor(Math.max(start, end - 1) / pageSize) };
  for (var pg = Math.floor(start / pageSize); pg * pageSize < end; pg++) {
    var entry = cache.get(cacheKey(viewId, pg));
    if (entry) {
      cache.delete(cacheKey(viewId, pg)); // mark as recently used
      cache.set(cacheKey(viewId, pg), entry);
      if (entry.rows.length < Math.min(pageSize, end - pg * pageSize)) {
        missing = true;
        // The rest of a page cut short, rows the index has found since the page was fetched, and
        // once more a page that came back empty.
        if (entry.partial ||
            (viewId === 0 && (fileRows > entry.fetchedAt || (entry.rows.length === 0 && !entry.retried)))) {
          entry.retried = entry.rows.length === 0;
          requestPage(pg);
        }
      }
    } else {
      missing = true;
      requestPage(pg);
    }
  }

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
  var row = getRow(Number(tr.dataset.row));
  var col = td.cellIndex - 1;
  if (row && col >= 0 && row.cells[col]) td.title = row.cells[col];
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
  updateStatus();
  post({ op: 'query', filter: filterText, sortColumn: sortColIndex, ascending: sortAsc }).then(function(reply) {
    if (seq !== querySeq || !reply || reply.cancelled || reply.stale) return;
    queryBusy = '';
    viewId = reply.view;
    viewCount = reply.count || 0;
    renderKey = '';
    container.scrollTop = 0;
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
  if (totalCols > colCount) {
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
