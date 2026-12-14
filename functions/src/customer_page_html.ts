// The customer confirmation page: one self-contained HTML document (no
// external files, fonts, analytics or third-party scripts). Data is fetched
// by POSTing the token from the address fragment to the same URL and is
// inserted only as text (never as HTML). The CSP nonce changes per response.
// Branding: the company name as a text heading; an optional small logo
// (settings/company.logoDataUrl, an embedded image) when one is configured.

const STYLE = `
:root{--ink:#17202a;--muted:#5d6670;--line:#dde1e6;--brand:#123c69;
--ok:#146c43;--okbg:#e7f4ec;--bad:#b42318;--badbg:#fdecea;--bg:#f3f5f7}
*{box-sizing:border-box}
body{margin:0;color:var(--ink);background:var(--bg);
font:16px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans",
"Noto Sans Tamil","Nirmala UI","Latha","Noto Sans Sinhala","Iskoola Pota",
sans-serif}
main{max-width:600px;margin:0 auto;padding:12px 12px 32px}
.num,.money td:last-child,.ref{font-variant-numeric:tabular-nums}
.brand{background:var(--brand);color:#fff;border-radius:14px;
padding:16px 18px;display:flex;gap:14px;align-items:center}
.brand img{height:56px;width:auto;max-width:120px;border-radius:8px;
flex:none}
.brand .name{font-size:1.3rem;font-weight:800;letter-spacing:.14em;
text-transform:uppercase;line-height:1.2}
.brand .contact{font-size:.85rem;opacity:.9;margin-top:2px}
.nowrap{white-space:nowrap}
.card{background:#fff;border:1px solid var(--line);border-radius:14px;
padding:16px;margin:12px 0}
.summary{display:flex;justify-content:space-between;align-items:center;
gap:12px;flex-wrap:wrap}
.eyebrow,h2{font-size:.75rem;color:var(--muted);text-transform:uppercase;
letter-spacing:.09em;font-weight:700;margin:0}
h2{margin:0 0 10px}
.ref{font-size:1.7rem;font-weight:800;letter-spacing:.08em}
.pill{font-weight:800;letter-spacing:.08em;border-radius:999px;
padding:6px 14px;font-size:.95rem}
.pill.ok{background:var(--okbg);color:var(--ok)}
.pill.bad{background:var(--badbg);color:var(--bad);font-size:1.15rem}
.alert{background:var(--badbg);color:var(--bad);border-radius:12px;
padding:12px 14px;font-weight:600;margin:12px 0}
.route{font-size:1.25rem;font-weight:700;overflow-wrap:anywhere}
.stops{color:var(--muted);font-size:.9rem}
.when{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:12px 0}
.when div{background:var(--bg);border-radius:10px;padding:8px 10px}
.when b{display:block;font-size:1.05rem}
.seats span{display:inline-block;min-width:2.6em;text-align:center;
border:1.5px solid var(--brand);color:var(--brand);border-radius:8px;
padding:2px 6px;margin:3px 6px 3px 0;font-weight:800}
.seats.released span{border-color:var(--line);color:var(--muted);
text-decoration:line-through}
dl{display:grid;grid-template-columns:minmax(120px,38%) 1fr;gap:4px 12px;
margin:10px 0 0}
dt{color:var(--muted)}dd{margin:0;overflow-wrap:anywhere}
table.money{width:100%;border-collapse:collapse}
.money td{padding:7px 0;border-bottom:1px solid var(--line);vertical-align:top}
.money td:last-child{text-align:right;white-space:nowrap;padding-left:12px}
.money tr.total td{font-weight:800;font-size:1.05rem;border-bottom:0}
.money tr.sub td{color:var(--muted);font-size:.9rem}
.state{margin-top:8px;font-weight:700}
.card h2:not(:first-child){margin-top:18px}
.list{list-style:none;padding:0;margin:8px 0 0}
.list li{display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap;
padding:8px 0;border-top:1px solid var(--line)}
.list .amt{font-weight:700;white-space:nowrap}
button{font:inherit;font-size:.95rem;padding:9px 14px;border-radius:10px;
border:1px solid #9aa3ad;background:#fff;color:var(--ink);cursor:pointer;
margin:4px 8px 4px 0}
button.primary{background:var(--brand);color:#fff;border-color:var(--brand)}
button.link{border:0;padding:2px 0;color:var(--brand);text-decoration:underline;
background:none;margin:0}
.foot{font-size:.85rem;color:var(--muted);margin:8px 2px}
label{display:block;font-weight:700;margin:12px 0 4px}
input{font:inherit;font-size:1.3rem;letter-spacing:.3em;width:8ch;
padding:8px 10px;border:1.5px solid #9aa3ad;border-radius:10px}
.msg{color:var(--bad);font-weight:600;min-height:1.5em}
.focus{border:2px solid var(--ok);background:#f4fbf6}
.focus .amount{font-size:1.5rem;font-weight:800}
#docs{display:none}
.doc{max-width:640px;margin:0 auto}
.doc .brand{background:none;color:#000;border-radius:0;padding:0 0 8px;
border-bottom:2px solid #000}
.doc .brand img{height:15mm;border-radius:2mm}
.doc .title{display:flex;justify-content:space-between;align-items:baseline;
gap:12px;margin:12px 0 4px}
.doc .label{font-weight:800;font-size:1.05rem;letter-spacing:.06em}
.doc .refline{font-weight:700;font-variant-numeric:tabular-nums}
.doc h2{margin:14px 0 6px}
.doc .sub{font-size:.85rem;color:var(--muted);margin:0 0 10px}
.doc .snapshot{margin-top:14px;font-size:.8rem;color:var(--muted);
border-top:1px solid var(--line);padding-top:6px}
.demo{background:#7a4b00;color:#fff;text-align:center;font-weight:700;
padding:6px 12px;font-size:.85rem;letter-spacing:.04em}
@media print{
@page{size:A5;margin:10mm}
body{background:#fff;font-size:10.5pt}
main{display:none}#docs{display:block}
#docs .doc{display:none}#docs .doc.printing{display:block}
dl,.money,.title{break-inside:avoid}
button{display:none}}
`;

const SCRIPT = `
(function () {
  var token = decodeURIComponent((location.hash || "").slice(1));
  // Last 4 phone digits for short links: kept in memory only.
  var check = "";
  var views = document.querySelectorAll("[data-view]");
  function show(name) {
    for (var i = 0; i < views.length; i++) {
      views[i].hidden = views[i].getAttribute("data-view") !== name;
    }
  }
  function el(tag, text, cls) {
    var e = document.createElement(tag);
    if (text !== null && text !== undefined) e.textContent = String(text);
    if (cls) e.className = cls;
    return e;
  }
  function add(parent, children) {
    children.forEach(function (c) { if (c) parent.appendChild(c); });
    return parent;
  }
  function rows(pairs) {
    var dl = el("dl");
    pairs.forEach(function (p) {
      if (p[1] === null || p[1] === undefined || p[1] === "") return;
      dl.appendChild(el("dt", p[0]));
      dl.appendChild(el("dd", p[1]));
    });
    return dl;
  }
  function money(lines) {
    var t = el("table", null, "money");
    lines.forEach(function (l) {
      if (!l || l[1] === null || l[1] === undefined) return;
      var tr = el("tr", null, l[2] || null);
      tr.appendChild(el("td", l[0]));
      tr.appendChild(el("td", l[1]));
      t.appendChild(tr);
    });
    return t;
  }
  function card(title, children) {
    var c = el("section", null, "card");
    if (title) c.appendChild(el("h2", title));
    return add(c, children);
  }
  function button(text, onClick, cls) {
    var b = el("button", text, cls || null);
    b.type = "button";
    b.addEventListener("click", onClick);
    return b;
  }
  function printDoc(id) {
    var docs = document.querySelectorAll("#docs .doc");
    for (var i = 0; i < docs.length; i++) {
      docs[i].classList.toggle("printing", docs[i].id === id);
    }
    window.print();
  }
  function brand(v) {
    var c = v.company;
    var b = el("header", null, "brand");
    if (c.logo) {
      var img = document.createElement("img");
      img.src = c.logo;
      img.alt = c.name;
      b.appendChild(img);
    }
    var text = add(el("div"), [el("div", c.name, "name")]);
    // Booking numbers on their own line; a line may break only between
    // numbers ("077 93 93 967 / 076 01 62 610"), never inside one.
    if (c.phone) {
      var tel = el("div", "Bookings: ", "contact");
      c.phone.split(/[/\\r\\n]+/).map(function (s) { return s.trim(); })
        .filter(Boolean).forEach(function (n, i) {
        if (i) tel.appendChild(document.createTextNode(" / "));
        tel.appendChild(el("span", n, "nowrap"));
      });
      text.appendChild(tel);
    }
    if (c.address) text.appendChild(el("div", c.address, "contact"));
    b.appendChild(text);
    return b;
  }
  function moneyLines(v) {
    if (v.cancelled) {
      return [["Booking total", v.total], ["Received", v.received],
        ["Refund due to you", v.refund.owedTotal],
        ["Returned so far", v.refund.returned],
        ["Still owed to you", v.refund.stillOwed, "total"]];
    }
    var lines = [["Fare", v.fareDetail, "sub"],
      ["Original total", v.originalTotal, "sub"], ["Total", v.total],
      ["Received", v.received], ["Balance due", v.balance, "total"]];
    // Some seats cancelled: money due back on those seats.
    if (v.refund) {
      lines.push(["Refund due to you", v.refund.owedTotal],
        ["Returned so far", v.refund.returned],
        ["Still owed to you", v.refund.stillOwed, "total"]);
    }
    return lines;
  }
  function tripRows(v) {
    return rows([["Passenger", v.passengerName], ["Phone", v.phoneMasked],
      ["Route", v.route], ["Stops", v.stops],
      ["Departure", v.departure + " (Sri Lankan time)"],
      ["Boarding stand", v.boardingPoint],
      ["Est. boarding time", v.boardingTime ?
        v.boardingTime + " (Sri Lankan time)" : null],
      ["Drop-off stand", v.dropOffPoint],
      ["Arrival", v.arrival ? v.arrival + " (Sri Lankan time)" : null],
      ["Bus", v.bus],
      ["Conductor No", v.conductorPhone],
      [v.cancelled ? "Seats (released)" : "Seats", v.seats],
      ["Cancelled seats (released)", v.cancelledSeats]]);
  }
  function snapshot(v) {
    return el("p", "Generated " + v.generatedAt + " (Sri Lankan time). " +
      "This is a snapshot: open your link for the latest details.",
      "snapshot");
  }
  function render(v) {
    var main = document.getElementById("booking");
    main.textContent = "";
    main.appendChild(brand(v));

    var summary = el("section", null, "card summary");
    add(summary, [add(el("div"), [el("div", "Booking reference", "eyebrow"),
      el("div", v.reference, "ref")]),
      el("div", v.status, "pill " + (v.cancelled ? "bad" : "ok"))]);
    main.appendChild(summary);
    var fi = -1;
    v.payments.forEach(function (p, i) {
      if (p.receiptNo === v.focusReceipt) fi = i;
    });
    if (fi >= 0) {
      var fp = v.payments[fi];
      main.appendChild(add(el("section", null, "card focus"), [
        el("h2", "Your payment"), el("div", fp.amount, "amount"),
        el("div", fp.date + " (Sri Lankan time) · " + fp.method),
        el("div", "Receipt " + fp.receiptNo +
          (fp.balanceAfter ? " · Balance after this payment: " +
            fp.balanceAfter : "")),
        button("Print this receipt", function () {
          printDoc("receipt-" + fi);
        }, "primary")]));
    }
    if (v.cancelled) {
      main.appendChild(el("div", "This booking was cancelled and is not " +
        "valid for travel. " + (v.seatsNote || ""), "alert"));
    } else if (v.partial) {
      main.appendChild(el("div", "Some seats were cancelled: " +
        v.cancelledSeats + " (released). Your booking stays valid for " +
        "seat" + (v.seatCount === 1 ? " " : "s ") + v.seats + ".", "alert"));
    }

    var trip = card("Your trip", [el("div", v.route, "route"),
      v.stops ? el("div", v.stops, "stops") : null]);
    var when = el("div", null, "when");
    add(when, [add(el("div"), [el("span", "Date", "eyebrow"),
      el("b", v.departureDate || "Not recorded")]),
      add(el("div"), [el("span", "Departs", "eyebrow"),
        el("b", v.departureTime || "Not recorded")])]);
    trip.appendChild(when);
    var seats = el("div", null, "seats" + (v.cancelled ? " released" : ""));
    seats.appendChild(el("div", v.cancelled ? "Seats (released)" :
      "Seats", "eyebrow"));
    v.seatNumbers.forEach(function (s) {
      seats.appendChild(el("span", s));
      seats.appendChild(document.createTextNode(" "));
    });
    seats.setAttribute("role", "group");
    seats.setAttribute("aria-label", (v.cancelled ? "Seats (released) " :
      "Seats ") + v.seats);
    trip.appendChild(seats);
    trip.appendChild(rows([["Passenger", v.passengerName],
      ["Phone", v.phoneMasked], ["Bus", v.bus],
      ["Boarding stand", v.boardingPoint],
      ["Est. boarding time", v.boardingTime ?
        v.boardingTime + " (Sri Lankan time)" : null],
      ["Drop-off stand", v.dropOffPoint],
      ["Conductor No", v.conductorPhone],
      ["ANR Hotline (if conductor unreachable)",
        v.conductorPhone && v.company && v.company.phone ?
          v.company.phone : null],
      ["Cancelled seats (released)", v.cancelledSeats],
      ["Arrives", v.arrivalTime], ["Times", "Sri Lankan time"]]));
    main.appendChild(trip);

    var pay = card(v.cancelled ? "Payments and refund" : "Fare and payments",
      [money(moneyLines(v)),
        el("div", v.cancelled ? v.refund.state : v.paymentState, "state")]);
    if (v.payments.length) {
      pay.appendChild(el("h2", "Payments received"));
      var list = el("ul", null, "list");
      v.payments.forEach(function (p, i) {
        var li = el("li");
        add(li, [el("span", p.date + ": " + p.amount + " (" + p.method + ")"),
          button("Print receipt " + p.receiptNo, function () {
            printDoc("receipt-" + i);
          }, "link")]);
        list.appendChild(li);
      });
      pay.appendChild(list);
    } else {
      pay.appendChild(el("p", "No payments have been recorded.", "foot"));
    }
    if (v.refunds.length) {
      pay.appendChild(el("h2", "Refunds returned"));
      var rl = el("ul", null, "list");
      v.refunds.forEach(function (r) {
        rl.appendChild(el("li", r.date + ": " + r.amount + " returned (" +
          r.method + ")"));
      });
      pay.appendChild(rl);
    }
    main.appendChild(pay);

    main.appendChild(card(null, [
      button("Print or save confirmation", function () {
        printDoc("confirmation");
      }, "primary"),
      button("Refresh", load)]));
    main.appendChild(el("p", "Updated " + v.generatedAt + " (Sri Lankan " +
      "time). This page only shows your booking: it does not take payments " +
      "or make changes. Link valid until " + v.linkExpires + ".", "foot"));
    if (v.company.footer) main.appendChild(el("p", v.company.footer, "foot"));

    var docs = document.getElementById("docs");
    docs.textContent = "";
    var conf = add(el("section", null, "doc"), [brand(v)]);
    conf.id = "confirmation";
    add(conf, [el("div", v.cancelled ? "CANCELLED: not valid for travel" :
      "BOOKING CONFIRMATION", "label title"),
    el("div", "Booking reference " + v.reference, "refline"),
    el("p", v.cancelled ? "This booking was cancelled." :
      "This is not a payment receipt.", "sub"), tripRows(v),
    el("h2", v.cancelled ? "Payments and refund" : "Fare and payments"),
    money(moneyLines(v)),
    el("div", v.cancelled ? v.refund.state : v.paymentState, "state"),
    v.company.footer ? el("p", v.company.footer, "sub") : null,
    snapshot(v)]);
    docs.appendChild(conf);
    v.payments.forEach(function (p, i) {
      var d = add(el("section", null, "doc"), [brand(v)]);
      d.id = "receipt-" + i;
      add(d, [el("div", "PAYMENT RECEIPT", "label title"),
        el("div", "Receipt no. " + p.receiptNo, "refline"),
        el("p", "Money received for booking " + v.reference + ".", "sub"),
        money([["Amount received", p.amount, "total"]]),
      rows([["Date received", p.date + " (Sri Lankan time)"],
        ["Method", p.method], ["Booking reference", v.reference],
        ["Passenger", v.passengerName], ["Route", v.route],
        ["Departure", v.departure + " (Sri Lankan time)"],
        ["Balance after this payment", p.balanceAfter]]),
      v.cancelled ? el("p", "This booking was later cancelled. See the " +
        "booking page for refund details.", "sub") : null,
      snapshot(v)]);
      docs.appendChild(d);
    });
  }
  function load() {
    if (!/^[A-Za-z0-9_-]{22}$/.test(token)) { show("invalid"); return; }
    show("loading");
    fetch(location.pathname, {method: "POST", cache: "no-store",
      credentials: "omit", referrerPolicy: "no-referrer",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify(check ? {token: token, check: check} :
        {token: token})})
      .then(function (r) {
        if (r.status === 429) { show("busy"); return null; }
        if (r.status === 401) {
          return r.json().then(function (b) { askDigits(b); return null; });
        }
        if (!r.ok) { show("invalid"); return null; }
        return r.json();
      })
      .then(function (v) { if (v) { render(v); show("booking"); } })
      .catch(function () { show("offline"); });
  }
  function askDigits(b) {
    check = "";
    document.getElementById("verify-msg").textContent =
      b && b.error === "verification_failed" ? "Those digits do not " +
        "match. Attempts left: " + b.attemptsLeft + "." : "";
    show("verify");
    var input = document.getElementById("last4");
    input.value = "";
    input.focus();
  }
  document.getElementById("verify-form").addEventListener("submit",
    function (e) {
      e.preventDefault();
      check = document.getElementById("last4").value.trim();
      load();
    });
  document.querySelectorAll("[data-action=retry]").forEach(function (b) {
    b.addEventListener("click", load);
  });
  // Opening another link in the same tab changes only the "#..." part,
  // which does not reload the page: load that booking instead, and never
  // leave the previous booking on screen.
  window.addEventListener("hashchange", function () {
    token = decodeURIComponent((location.hash || "").slice(1));
    check = "";
    document.getElementById("booking").textContent = "";
    document.getElementById("docs").textContent = "";
    load();
  });
  load();
})();
`;

// Shown on the local demo only, also on printed documents.
const DEMO_STRIP = "<div class=\"demo\">DEMONSTRATION: sample data. Not a " +
  "real booking, payment or receipt.</div>";

/**
 * The page.
 * @param {string} nonce Per-response CSP nonce.
 * @param {boolean} demo Show the demonstration strip (local demo only).
 * @return {string} HTML.
 */
export function pageHtml(nonce: string, demo = false): string {
  return `<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex, nofollow, noarchive">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="light">
<title>Your booking</title>
<style nonce="${nonce}">${STYLE}</style>
</head><body>
${demo ? DEMO_STRIP : ""}<main>
<section class="card" data-view="loading"><p>Loading your booking…</p></section>
<section class="card" data-view="invalid" hidden><h1>Link not valid</h1>
<p>This link is not valid, has expired or was replaced. Please contact the
bus company for your booking details.</p></section>
<section class="card" data-view="verify" hidden><h1>Confirm it is you</h1>
<p>For your privacy, enter the last 4 digits of the mobile number this
message was sent to.</p>
<form id="verify-form"><label for="last4">Last 4 digits</label>
<input id="last4" inputmode="numeric" autocomplete="off" maxlength="4"
pattern="[0-9]{4}" required>
<p id="verify-msg" class="msg" role="status"></p>
<button type="submit" class="primary">View my booking</button></form>
</section>
<section class="card" data-view="busy" hidden><h1>Please wait</h1>
<p>Too many requests. Please try again in a minute.</p>
<button type="button" data-action="retry">Try again</button></section>
<section class="card" data-view="offline" hidden><h1>Could not load</h1>
<p>Check your internet connection and try again.</p>
<button type="button" data-action="retry">Try again</button></section>
<div id="booking" data-view="booking" hidden></div>
</main>
<div id="docs"></div>
<script nonce="${nonce}">${SCRIPT}</script>
</body></html>`;
}

/**
 * A short page when the service is not available here.
 * @return {string} HTML.
 */
export function unavailableHtml(): string {
  return "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" +
    "<meta name=\"robots\" content=\"noindex\"><title>Not available</title>" +
    "</head><body><p>This page is not available.</p></body></html>";
}
