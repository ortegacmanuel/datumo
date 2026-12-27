// Datumo IDE — view, verify, inspect. Served by Datumo.IDE; no build step,
// no framework. The server renders the model; this only makes it a canvas:
// pan and zoom, select and trace, the panel, the lenses, the palette.
(function () {
  "use strict";
  var $ = function (sel, root) { return (root || document).querySelector(sel); };
  var $$ = function (sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); };

  var canvas = $("#canvas");
  var panel = $("#panel"), panelBody = $("#panel-body");
  var index = JSON.parse($("#index").textContent);
  var state = { c: null, sel: null, lens: "model", views: {} };
  var MIN = 0.15, MAX = 2.5, FAR = 0.55;

  // Slice statuses, from the tree, onto the canvas (for the verify lens).
  var statusOf = {};
  $$(".sl-row").forEach(function (a) {
    var dot = $(".dot", a);
    statusOf[a.dataset.slice] = dot ? dot.className.replace(/.*st-/, "") : "none";
  });
  $$(".node, .col").forEach(function (el) {
    el.classList.add("st-" + (statusOf[el.dataset.slice] || "none"));
  });

  // ---- views: one transform per chapter, kept across reloads
  try { state.views = JSON.parse(sessionStorage.getItem("datumo-ide-views") || "{}"); } catch (e) {}
  function saveViews() { try { sessionStorage.setItem("datumo-ide-views", JSON.stringify(state.views)); } catch (e) {} }

  function svgOf(c) { return $('svg.chapter[data-chapter="' + c + '"]'); }
  function view() { return state.views[state.c]; }

  function apply() {
    var svg = svgOf(state.c), v = view();
    if (!svg || !v) return;
    $(".viewport", svg).setAttribute("transform", "translate(" + v.x + " " + v.y + ") scale(" + v.k + ")");
    svg.classList.toggle("far", v.k < FAR);
    laneLabels(svg, v);
    saveViews();
  }

  // The lanes' names, horizontal and whole, pinned to the canvas's left
  // edge while you pan (since 0.7.104): they follow each lane's height.
  // Hidden on the overview's cards, where the lanes don't show.
  var labels = $("#lane-labels");
  // Where the content starts when a page opens or fits: right of the
  // labels, so they cover nothing until you pan under them.
  function labelsWidth(svg) {
    if (!labels) return 0;
    buildLabels(svg);
    var was = labels.hidden, w = 0;
    labels.hidden = false;
    $$(".lane-label", labels).forEach(function (d) { d.hidden = false; w = Math.max(w, d.offsetWidth); });
    labels.hidden = was;
    return w;
  }
  function buildLabels(svg) {
    if (labels.dataset.for !== state.c) {
      labels.innerHTML = "";
      $$("rect.lane", svg).forEach(function (r) {
        var d = el("div", "lane-label", r.dataset.name || "");
        d.dataset.y = r.getAttribute("y");
        d.dataset.h = r.getAttribute("height");
        labels.appendChild(d);
      });
      labels.dataset.for = state.c;
    }
  }
  function laneLabels(svg, v) {
    if (!labels) return;
    buildLabels(svg);
    var hide = svg.classList.contains("ov") && svg.classList.contains("far");
    labels.hidden = hide;
    if (hide) return;
    $$(".lane-label", labels).forEach(function (d) {
      var top = v.y + (+d.dataset.y) * v.k, h = (+d.dataset.h) * v.k;
      d.style.top = top + "px";
      d.style.height = h + "px";
      d.hidden = h < 14;
    });
  }

  function fit() {
    var svg = svgOf(state.c);
    if (!svg) return;
    var w = +svg.dataset.w, h = +svg.dataset.h, cw = canvas.clientWidth, ch = canvas.clientHeight;
    var inset = labelsWidth(svg);
    var k = Math.max(MIN, Math.min(1, (cw - 40 - inset) / w, (ch - 40) / h));
    state.views[state.c] = { k: k, x: Math.max(20 + inset, (cw - w * k) / 2), y: Math.max(20, (ch - h * k) / 2) };
    apply();
  }

  // Where a chapter opens: its height on screen, never too small to read,
  // from its first slice — then you pan along the flow, as on a board.
  function readable() {
    var svg = svgOf(state.c);
    if (!svg) return;
    var w = +svg.dataset.w, h = +svg.dataset.h, cw = canvas.clientWidth, ch = canvas.clientHeight;
    var k = Math.max(0.7, Math.min(1, (ch - 30) / h));
    var inset = labelsWidth(svg);
    var x = w * k < cw - inset ? Math.max(inset, (cw - w * k) / 2) : inset;
    state.views[state.c] = { k: k, x: x, y: 10 };
    apply();
  }

  function zoomAt(factor, px, py) {
    var v = view();
    var k = Math.max(MIN, Math.min(MAX, v.k * factor));
    v.x = px - (px - v.x) * (k / v.k);
    v.y = py - (py - v.y) * (k / v.k);
    v.k = k;
    apply();
  }

  function centerOn(el) {
    var t = el.getAttribute("transform").match(/translate\(([-\d.]+) ([-\d.]+)\)/);
    var r = $("rect", el);
    var x = +t[1] + (+r.getAttribute("width")) / 2, y = +t[2] + (+r.getAttribute("height")) / 2;
    var v = view();
    v.k = Math.max(v.k, 0.8);
    var covered = panel.hidden ? 0 : panel.offsetWidth;
    v.x = (canvas.clientWidth - covered) / 2 - x * v.k;
    v.y = canvas.clientHeight / 2 - y * v.k;
    apply();
  }

  // ---- chapters
  // "o" is the overview (since 0.7.104): the whole model, names only;
  // zoomed out, a card per chapter.
  function showChapter(c) {
    c = String(c);
    if (!svgOf(c)) c = svgOf("o") ? "o" : $("svg.chapter").dataset.chapter;
    if (state.c !== c) clearSelection();
    state.c = c;
    $$("svg.chapter").forEach(function (s) { s.toggleAttribute("hidden", s.dataset.chapter !== c); });
    $$(".ch").forEach(function (li) { li.classList.toggle("on", li.dataset.chapter === c); });
    crumb(c);
    if (c === "o" && state.lens === "model") closePanel();
    if (!state.views[c]) (c === "o" ? fit() : readable()); else apply();
  }

  // Where you are: the overview, or the overview and a chapter.
  function crumb(c) {
    var nav = $("#crumb");
    if (!nav) return;
    nav.innerHTML = "";
    var home = el("a", "crumb-home" + (c === "o" ? " on" : ""), "Overview");
    home.href = "#o";
    home.addEventListener("click", function (ev) { ev.preventDefault(); showChapter("o"); setHash(); });
    nav.appendChild(home);
    if (c === "o") return;
    var li = $('.ch[data-chapter="' + c + '"] .ch-name');
    nav.appendChild(el("span", "crumb-sep", "›"));
    nav.appendChild(el("span", "crumb-here", li ? li.textContent.replace(/^(\d+)/, "$1 · ") : ""));
  }

  // ---- selection and trace
  function clearSelection() {
    state.sel = null;
    $$("svg.tracing").forEach(function (s) { s.classList.remove("tracing"); });
    $$(".hl, .sel").forEach(function (el) { el.classList.remove("hl", "sel"); });
    $$(".sl-row.on").forEach(function (el) { el.classList.remove("on"); });
  }

  function trace(ids) {
    var svg = svgOf(state.c);
    var set = {};
    ids.forEach(function (id) { set[id] = true; });
    $$(".edge", svg).forEach(function (e) {
      if (set[e.dataset.from] || set[e.dataset.to]) {
        e.classList.add("hl");
        $('.node[data-id="' + e.dataset.from + '"]', svg).classList.add("hl");
        $('.node[data-id="' + e.dataset.to + '"]', svg).classList.add("hl");
      }
    });
    ids.forEach(function (id) { var n = $('.node[data-id="' + id + '"]', svg); if (n) n.classList.add("hl", "sel"); });
    svg.classList.add("tracing");
  }

  function selectNode(id, center) {
    clearSelection();
    var svg = svgOf(state.c), node = $('.node[data-id="' + id + '"]', svg);
    if (!node) return;
    state.sel = { n: id, s: node.dataset.slice };
    trace([id]);
    markSlice(node.dataset.slice);
    openCard(node.dataset.slice);
    if (state.lens === "live") liveDetails(node);
    if (state.lens === "inspect" && node.dataset.view) inspectForm(node.dataset.view);
    if (center) centerOn(node);
    setHash();
  }

  function selectSlice(sid, center) {
    clearSelection();
    var svg = svgOf(state.c);
    var ids = $$('.node[data-slice="' + sid + '"]', svg).map(function (n) { return n.dataset.id; });
    if (!ids.length) return;
    state.sel = { s: sid };
    trace(ids);
    markSlice(sid);
    openCard(sid);
    var v = $('.node[data-slice="' + sid + '"][data-view]', svg);
    if (state.lens === "inspect" && v) inspectForm(v.dataset.view);
    if (center) centerOn($('.node[data-slice="' + sid + '"]', svg));
    setHash();
  }

  function markSlice(sid) {
    var row = $('.sl-row[data-slice="' + sid + '"]');
    if (row) { row.classList.add("on"); row.scrollIntoView({ block: "nearest" }); }
  }

  // ---- the panel
  function openTemplate(id) {
    var t = document.getElementById(id);
    if (!t) return;
    panelBody.innerHTML = "";
    panelBody.appendChild(t.content.cloneNode(true));
    panel.hidden = false;
  }
  function openCard(sid) { openTemplate("card-" + sid); }
  function closePanel() { panel.hidden = true; }

  // Links inside cards and the verification ("#c2-s3") go to the slice.
  panel.addEventListener("click", function (ev) {
    var a = ev.target.closest("a[href^='#c']");
    if (!a) return;
    var m = a.getAttribute("href").match(/^#c(\d+)-s(\d+)$/);
    if (!m) return;
    ev.preventDefault();
    showChapter(m[1]);
    selectSlice("s" + m[1] + "-" + m[2], true);
  });
  $(".panel-close").addEventListener("click", function () { closePanel(); clearSelection(); setHash(); });

  // ---- lenses
  function setLens(lens) {
    state.lens = lens;
    document.body.className = "lens-" + lens;
    $$(".rail button").forEach(function (b) { b.classList.toggle("on", b.dataset.lens === lens); });
    if (lens === "verify" && !state.sel) openTemplate("verify-summary");
    if (lens === "model" && !state.sel) closePanel();
    if (lens === "live" || lens === "inspect") startLive(); else stopLive();
    if (lens === "inspect" && !state.sel) inspectSummary();
    setHash();
  }
  $$(".rail button").forEach(function (b) { b.addEventListener("click", function () { setLens(b.dataset.lens); }); });
  $$("[data-lens-link]").forEach(function (a) {
    a.addEventListener("click", function (ev) {
      ev.preventDefault(); clearSelection(); setLens(a.dataset.lensLink);
      if (a.dataset.lensLink === "verify") openTemplate("verify-summary");
    });
  });

  // ---- the live lens: the running app, through /live.json (read-only)
  var live = { timer: null, data: null }, SVGNS = "http://www.w3.org/2000/svg";
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
  function fmt(n) { return n >= 10000 ? Math.round(n / 1000) + "k" : String(n); }

  function startLive() {
    if (live.timer) return;
    (function tick() {
      fetch("/live.json", { cache: "no-store" })
        .then(function (r) { return r.json(); })
        .then(function (d) { live.data = d; renderLive(d); })
        .catch(function () { renderLive({ attached: true, error: "the IDE didn't answer" }); })
        .then(function () { if (state.lens === "live") live.timer = setTimeout(tick, 3000); });
    })();
  }
  function stopLive() { clearTimeout(live.timer); live.timer = null; }

  function badge(node, text, cls) {
    var b = $("g.live-badge", node);
    if (!b) {
      b = document.createElementNS(SVGNS, "g");
      b.appendChild(document.createElementNS(SVGNS, "rect"));
      b.appendChild(document.createElementNS(SVGNS, "text"));
      node.appendChild(b);
    }
    var w = +$("rect.body", node).getAttribute("width"), tw = text.length * 6.4 + 14;
    var r = $("rect", b), t = $("text", b);
    b.setAttribute("class", "live-badge " + (cls || ""));
    r.setAttribute("x", w - tw + 6); r.setAttribute("y", -9);
    r.setAttribute("width", tw); r.setAttribute("height", 17); r.setAttribute("rx", 8.5);
    t.setAttribute("x", w + 6 - tw / 2); t.setAttribute("y", 3.5); t.setAttribute("text-anchor", "middle");
    t.textContent = text;
  }

  function automationText(a) {
    if (a.error) return ["?", "err"];
    if (!a.managed) return null;
    if (a.busy) return ["in a long pass", "busy"];
    var parked = Array.isArray(a.parked) ? a.parked.length : 0;
    var todo = typeof a.todo === "number" ? a.todo : "?";
    var text = (a.running ? "" : "stopped · ") + "to do " + todo + (parked ? " · parked " + parked : "");
    return [text, parked || a.todo && a.todo.error ? "err" : !a.running ? "off" : todo > 0 ? "busy" : "ok"];
  }

  function renderLive(d) {
    $(".chip-live").textContent = !d.attached ? "not attached" : d.error ? "⚠ " + d.node : "● " + d.node;
    $(".chip-live").className = "chip chip-live " + (!d.attached ? "" : d.error ? "bad" : "ok");
    $$("g.live-badge").forEach(function (b) { b.remove(); });
    if (d.attached && !d.error) {
      $$(".node[data-event]").forEach(function (n) {
        var c = d.events[n.dataset.event];
        if (typeof c === "number") badge(n, fmt(c), c ? "" : "zero");
        else if (c && c.error) badge(n, "?", "err");
      });
      $$(".node[data-automation]").forEach(function (n) {
        var a = d.automations[n.dataset.automation], t = a && automationText(a);
        if (t) badge(n, t[0], t[1]);
      });
    }
    if (!state.sel && state.lens === "live") liveSummary(d);
  }

  function liveSummary(d) {
    var box = el("div", "live");
    box.appendChild(el("h2", null, "Live"));
    if (!d.attached) {
      box.appendChild(el("p", null, "The IDE isn't attached to a running app. Start the app as a node and attach:"));
      box.appendChild(el("pre", null, "iex --sname app -S mix phx.server\nmix datumo.ide --node app"));
      box.appendChild(el("p", "muted", "It only reads: event counts, each automation's to-do list and parked rows, the last events of a type."));
    } else if (d.error) {
      box.appendChild(el("p", "bad", d.node + ": " + d.error));
    } else {
      box.appendChild(el("p", "muted", d.node + " · Datumo " + d.datumo + " · " + d.at));
      var autos = Object.keys(d.automations).sort();
      box.appendChild(el("h3", null, "Automations"));
      var t = el("table");
      autos.forEach(function (name) {
        var a = d.automations[name], tx = automationText(a), tr = el("tr", tx ? "st-" + tx[1] : "");
        tr.appendChild(el("td", null, name));
        tr.appendChild(el("td", null, tx ? tx[0] : "run by the app"));
        t.appendChild(tr);
        (Array.isArray(a.parked) ? a.parked : []).forEach(function (p) {
          var r = el("tr", "why"), td = el("td", null, "parked " + p.key + " after " + p.attempts + " attempt(s): " + p.reason);
          td.colSpan = 2; r.appendChild(td); t.appendChild(r);
        });
      });
      box.appendChild(t);
      var types = Object.keys(d.events).sort(function (a, b) { return (d.events[b] | 0) - (d.events[a] | 0); });
      var total = types.reduce(function (s, k) { return s + (d.events[k] | 0); }, 0);
      box.appendChild(el("h3", null, "Events · " + fmt(total)));
      var te = el("table");
      types.forEach(function (k) {
        var tr = el("tr");
        tr.appendChild(el("td", null, k));
        var c = d.events[k];
        tr.appendChild(el("td", "num", typeof c === "number" ? String(c) : "?"));
        te.appendChild(tr);
      });
      box.appendChild(te);
    }
    panelBody.innerHTML = "";
    panelBody.appendChild(box);
    panel.hidden = false;
  }

  // Below a selected node's card: the last events of its type, or its parked rows.
  function liveDetails(node) {
    var d = live.data;
    if (!d || !d.attached || d.error) return;
    var box = el("div", "live");
    panelBody.appendChild(box);
    if (node.dataset.automation) {
      var a = d.automations[node.dataset.automation];
      if (a && Array.isArray(a.parked) && a.parked.length) {
        box.appendChild(el("h3", null, "Parked rows"));
        a.parked.forEach(function (p) { box.appendChild(el("pre", null, p.key + "\n" + p.reason + " (" + p.attempts + " attempts)")); });
      }
      return;
    }
    var type = node.dataset.event;
    if (!type) return;
    box.appendChild(el("h3", null, "Last " + type + " on " + d.node));
    fetch("/live/events.json?type=" + encodeURIComponent(type), { cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (res) {
        if (res.error) { box.appendChild(el("p", "bad", res.error)); return; }
        if (!res.events.length) box.appendChild(el("p", "muted", "none yet"));
        res.events.forEach(function (e) {
          box.appendChild(el("div", "muted", "#" + e.store_position + (e.event_tags && e.event_tags.length ? " · " + e.event_tags.join(" ") : "")));
          box.appendChild(el("pre", null, JSON.stringify(e.event_data, null, 2)));
        });
      });
  }

  // ---- the inspect lens: a view, read now on the running app
  function attachedOr(box) {
    var d = live.data;
    if (d && d.attached && !d.error) return true;
    box.appendChild(el("p", "muted", d && d.attached ? (d.node + ": " + d.error) :
      "Reading a view needs the running app: mix datumo.ide --node app"));
    return false;
  }

  function inspectSummary() {
    var box = el("div", "live");
    box.appendChild(el("h2", null, "Inspect"));
    box.appendChild(el("p", "muted", "Read a view as the running app serves it now, with the arguments you give. It reads as the system: every row, no actor's scope."));
    var views = $$(".node[data-view]", svgOf(state.c));
    if (!views.length) box.appendChild(el("p", "muted", "This chapter has no views."));
    var ul = el("ul", "views");
    views.forEach(function (n) {
      var li = el("li"), a = el("a", null, n.dataset.view);
      a.href = "#";
      a.addEventListener("click", function (ev) { ev.preventDefault(); selectNode(n.dataset.id, true); });
      li.appendChild(a);
      ul.appendChild(li);
    });
    box.appendChild(ul);
    panelBody.innerHTML = "";
    panelBody.appendChild(box);
    panel.hidden = false;
  }

  function inspectForm(view) {
    // first in the panel: in this lens it's what you came for; the card follows
    var box = el("div", "live inspect");
    panelBody.insertBefore(box, panelBody.firstChild);
    box.appendChild(el("h3", null, "Read " + view + " now"));
    if (!live.data) {
      box.appendChild(el("p", "muted", "…"));
      setTimeout(function () { panelBody.removeChild(box); inspectForm(view); }, 500);
      return;
    }
    if (!attachedOr(box)) return;
    var key = "datumo-args:" + view, row = el("div", "row");
    var input = el("input");
    input.placeholder = "id, or key=value&key=value; empty for none";
    input.value = sessionStorage.getItem(key) || "";
    var btn = el("button", "btn", "Read"), out = el("div");
    row.appendChild(input);
    row.appendChild(btn);
    box.appendChild(row);
    box.appendChild(out);
    function read() {
      sessionStorage.setItem(key, input.value);
      out.innerHTML = "";
      out.appendChild(el("p", "muted", "reading…"));
      fetch("/live/view.json?name=" + encodeURIComponent(view) + "&args=" + encodeURIComponent(input.value), { cache: "no-store" })
        .then(function (r) { return r.json(); })
        .then(function (res) {
          out.innerHTML = "";
          if (res.error) { out.appendChild(el("p", "bad", res.error)); return; }
          out.appendChild(el("div", "muted", "args " + res.args + " · " + res.ms + " ms · on " + live.data.node));
          out.appendChild(el("pre", "result", res.result));
        })
        .catch(function () { out.innerHTML = ""; out.appendChild(el("p", "bad", "the IDE didn't answer")); });
    }
    btn.addEventListener("click", read);
    input.addEventListener("keydown", function (ev) { ev.stopPropagation(); if (ev.key === "Enter") read(); });
  }

  // ---- the URL: #c=3&s=s3-2&n=n3-2-c&lens=verify
  function setHash() {
    if (state.c === "o") {
      history.replaceState(null, "", "#o" + (state.lens !== "model" ? "&lens=" + state.lens : ""));
      return;
    }
    var parts = ["c=" + state.c];
    if (state.sel && state.sel.n) parts.push("n=" + state.sel.n);
    else if (state.sel && state.sel.s) parts.push("s=" + state.sel.s);
    if (state.lens !== "model") parts.push("lens=" + state.lens);
    history.replaceState(null, "", "#" + parts.join("&"));
  }
  function readHash() {
    var h = {};
    location.hash.replace(/^#/, "").split("&").forEach(function (kv) {
      if (kv === "o") { h.c = "o"; return; }
      var i = kv.indexOf("=");
      if (i > 0) h[kv.slice(0, i)] = decodeURIComponent(kv.slice(i + 1));
    });
    return h;
  }
  function route() {
    var h = readHash();
    showChapter(h.c || state.c || "o");
    if (h.lens) setLens(h.lens);
    if (h.n) selectNode(h.n, false);
    else if (h.s) selectSlice(h.s, false);
  }

  // ---- mouse: pan, zoom, select
  var drag = null;
  canvas.addEventListener("mousedown", function (ev) {
    if (ev.button !== 0 || ev.target.closest(".zoom")) return;
    drag = { x: ev.clientX, y: ev.clientY, moved: false };
    canvas.classList.add("panning");
  });
  window.addEventListener("mousemove", function (ev) {
    if (!drag) return;
    var dx = ev.clientX - drag.x, dy = ev.clientY - drag.y;
    if (!drag.moved && Math.abs(dx) + Math.abs(dy) < 4) return;
    drag.moved = true;
    var v = view();
    v.x += dx; v.y += dy;
    drag.x = ev.clientX; drag.y = ev.clientY;
    apply();
  });
  window.addEventListener("mouseup", function (ev) {
    if (!drag) return;
    var moved = drag.moved;
    drag = null;
    canvas.classList.remove("panning");
    if (moved) return;
    var ov = ev.target.closest && ev.target.closest(".ov-step, .ov-card, .ov-big, .ov-link");
    if (ov) { overviewClick(ov); return; }
    var node = ev.target.closest && ev.target.closest(".node");
    var head = ev.target.closest && ev.target.closest(".slice-head");
    if (node && node.dataset.target) { goToEvent(node); return; }
    if (node) selectNode(node.dataset.id, false);
    else if (head) selectSlice(head.dataset.slice, false);
    else if (canvas.contains(ev.target)) { clearSelection(); if (state.lens === "model") closePanel(); setHash(); }
  });
  canvas.addEventListener("wheel", function (ev) {
    ev.preventDefault();
    var r = canvas.getBoundingClientRect();
    if (ev.ctrlKey || ev.metaKey || !ev.shiftKey && Math.abs(ev.deltaX) < 1) {
      zoomAt(Math.exp(-ev.deltaY * (ev.ctrlKey ? 0.01 : 0.0015)), ev.clientX - r.left, ev.clientY - r.top);
    } else {
      var v = view();
      v.x -= ev.shiftKey ? ev.deltaY : ev.deltaX;
      v.y -= ev.shiftKey ? 0 : ev.deltaY;
      apply();
    }
  }, { passive: false });

  $$(".zoom button").forEach(function (b) {
    b.addEventListener("click", function () {
      if (b.dataset.zoom === "fit") return fit();
      zoomAt(b.dataset.zoom === "in" ? 1.25 : 0.8, canvas.clientWidth / 2, canvas.clientHeight / 2);
    });
  });
  $("#fit").addEventListener("click", fit);

  // The overview: a step or a card opens its chapter; a link lists its reads.
  function overviewClick(el) {
    if (el.classList.contains("ov-link")) { clearSelection(); openTemplate("link-" + el.dataset.link); return; }
    showChapter(el.dataset.target);
    if (el.dataset.slice) selectSlice(el.dataset.slice, true);
    else { clearSelection(); setHash(); }
  }

  // A portal: the event in the chapter that produces it. A repeat: the
  // slice it shows again.
  function goToEvent(portal) {
    if (portal.dataset.original) {
      var original = index.filter(function (e) { return e.kind === "slice" && e.c === +portal.dataset.target && e.label === portal.dataset.original; })[0];
      showChapter(portal.dataset.target);
      if (original) selectSlice(original.s, true);
      return;
    }
    var name = $(".title", portal).textContent.replace(/^↗ /, "");
    var hit = index.filter(function (e) { return e.kind === "event" && e.c === +portal.dataset.target && e.label === name; })[0];
    showChapter(portal.dataset.target);
    if (hit) selectNode(hit.n, true);
  }

  // ---- the tree
  $$(".ch-row").forEach(function (a) {
    a.addEventListener("click", function (ev) { ev.preventDefault(); showChapter(a.parentNode.dataset.chapter); clearSelection(); setHash(); });
  });
  $$(".sl-row").forEach(function (a) {
    a.addEventListener("click", function (ev) {
      ev.preventDefault();
      showChapter(a.dataset.slice.replace(/^s(\d+)-.*/, "$1"));
      selectSlice(a.dataset.slice, true);
    });
  });

  // ---- the palette: search and go, nothing else
  var pal = $("#palette"), input = $("#palette-input"), list = $("#palette-list"), hits = [], on = 0;
  function norm(s) { return s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase(); }
  index.forEach(function (e) { e.name = norm((e.no ? e.no + " " : "") + e.label); e.key = norm((e.no ? e.no + " " : "") + e.label + " " + (e.sub || "")); });
  function openPalette() { pal.hidden = false; input.value = ""; search(); input.focus(); }
  function closePalette() { pal.hidden = true; }
  function search() {
    var words = norm(input.value).split(/\s+/).filter(Boolean);
    // Names that match come first, then what matches only by its chapter.
    var inName = [], inChapter = [];
    index.forEach(function (e) {
      if (!words.every(function (w) { return e.key.indexOf(w) >= 0; })) return;
      (words.every(function (w) { return e.name.indexOf(w) >= 0; }) ? inName : inChapter).push(e);
    });
    hits = inName.concat(inChapter).slice(0, 60);
    on = 0;
    list.innerHTML = "";
    hits.forEach(function (e, i) {
      var li = document.createElement("li");
      li.innerHTML = '<span class="pk"></span><span class="pl"></span><span class="ps"></span>';
      li.children[0].textContent = e.kind;
      li.children[1].textContent = (e.no ? e.no + " " : "") + e.label;
      li.children[2].textContent = e.sub || "";
      li.addEventListener("mousedown", function (ev) { ev.preventDefault(); go(e); });
      list.appendChild(li);
    });
    mark();
  }
  function mark() { $$("li", list).forEach(function (li, i) { li.classList.toggle("on", i === on); if (i === on) li.scrollIntoView({ block: "nearest" }); }); }
  function go(e) {
    closePalette();
    showChapter(e.c);
    if (e.n) selectNode(e.n, true);
    else if (e.s) selectSlice(e.s, true);
    else { clearSelection(); fit(); setHash(); }
  }
  input.addEventListener("input", search);
  input.addEventListener("keydown", function (ev) {
    if (ev.key === "ArrowDown") { on = Math.min(on + 1, hits.length - 1); mark(); ev.preventDefault(); }
    else if (ev.key === "ArrowUp") { on = Math.max(on - 1, 0); mark(); ev.preventDefault(); }
    else if (ev.key === "Enter" && hits[on]) go(hits[on]);
    else if (ev.key === "Escape") closePalette();
  });
  pal.addEventListener("mousedown", function (ev) { if (ev.target === pal) closePalette(); });
  $("#palette-open").addEventListener("click", openPalette);

  // ---- keys
  document.addEventListener("keydown", function (ev) {
    if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === "k") { ev.preventDefault(); openPalette(); return; }
    if (!pal.hidden || /INPUT|TEXTAREA/.test(document.activeElement.tagName)) return;
    if (ev.key === "Escape") { clearSelection(); closePanel(); setHash(); }
    else if (ev.key === "f" || ev.key === "F") fit();
    else if (ev.key === "o" || ev.key === "O") { showChapter("o"); setHash(); }
    else if (ev.key === "+" || ev.key === "=") zoomAt(1.25, canvas.clientWidth / 2, canvas.clientHeight / 2);
    else if (ev.key === "-") zoomAt(0.8, canvas.clientWidth / 2, canvas.clientHeight / 2);
    else if (ev.key === "/") { ev.preventDefault(); openPalette(); }
  });
  window.addEventListener("resize", function () { apply(); });

  // ---- changes: the server recompiles when asked; reload when it differs
  var stamp = document.body.dataset.stamp, dot = $(".live-dot");
  (function poll() {
    setTimeout(function () {
      fetch("/stamp", { cache: "no-store" })
        .then(function (r) { if (!r.ok) throw r; return r.text(); })
        .then(function (s) { dot.classList.remove("down"); if (s !== stamp) location.reload(); else poll(); })
        .catch(function () { dot.classList.add("down"); poll(); });
    }, 2000);
  })();

  route();
  // the status bar says whether the IDE is attached, whatever the lens
  if (state.lens !== "live")
    fetch("/live.json", { cache: "no-store" }).then(function (r) { return r.json(); }).then(function (d) { live.data = d; renderLive(d); });
})();
