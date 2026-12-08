// The customer confirmation page: one self-contained HTML document (no
// external files, fonts, analytics or third-party scripts). Data is fetched
// by POSTing the token from the address fragment to the same URL and is
// inserted only as text (never as HTML). The CSP nonce changes per response.

const STYLE = `
:root{--ink:#1d1d1f;--muted:#5b5b60;--line:#d9d9de;--ok:#13653a;--bad:#a1121b}
*{box-sizing:border-box}
body{margin:0;font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,
"Noto Sans","Noto Sans Tamil","Noto Sans Sinhala",sans-serif;color:var(--ink);
background:#f4f4f6}
main{max-width:640px;margin:0 auto;padding:16px}
.card{background:#fff;border:1px solid var(--line);border-radius:12px;
padding:16px;margin:0 0 12px}
h1{font-size:1.3rem;margin:0 0 4px}h2{font-size:1.05rem;margin:0 0 8px}
.muted{color:var(--muted);font-size:.9rem}
.status{font-weight:800;font-size:1.25rem;letter-spacing:.04em;
padding:10px 12px;border-radius:10px;margin:0 0 12px;text-align:center}
.status.ok{background:#e6f4ec;color:var(--ok)}
.status.bad{background:#fde8ea;color:var(--bad);font-size:1.6rem}
dl{display:grid;grid-template-columns:minmax(110px,40%) 1fr;
gap:6px 12px;margin:0}
dt{color:var(--muted)}dd{margin:0;overflow-wrap:anywhere}
dd.strong{font-weight:700}
ul{padding-left:18px;margin:6px 0}
button{font:inherit;padding:10px 14px;border-radius:10px;border:1px solid #888;
background:#fff;margin:4px 8px 4px 0;cursor:pointer}
button.primary{background:#1d4e89;color:#fff;border-color:#1d4e89}
#docs{display:none}
.doc{max-width:640px;margin:0 auto;padding:24px}
.doc h1{font-size:1.4rem}.doc .label{font-weight:800;font-size:1.1rem;
border:2px solid var(--ink);padding:6px 10px;display:inline-block;margin:8px 0}
.doc .snapshot{margin-top:18px;font-size:.85rem;color:var(--muted)}
@media print{
body{background:#fff}main{display:none}#docs{display:block}
#docs .doc{display:none}#docs .doc.printing{display:block}
dl,.label{break-inside:avoid}
button{display:none}}
`;

const SCRIPT = `
(function () {
  var token = decodeURIComponent((location.hash || "").slice(1));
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
  function rows(pairs) {
    var dl = el("dl");
    pairs.forEach(function (p) {
      if (p[1] === null || p[1] === undefined || p[1] === "") return;
      dl.appendChild(el("dt", p[0]));
      dl.appendChild(el("dd", p[1], p[2] ? "strong" : null));
    });
    return dl;
  }
  function card(title, children) {
    var c = el("section", null, "card");
    if (title) c.appendChild(el("h2", title));
    children.forEach(function (x) { if (x) c.appendChild(x); });
    return c;
  }
  function button(text, onClick, primary) {
    var b = el("button", text, primary ? "primary" : null);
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
  function companyLines(v) {
    var c = v.company;
    return [el("h1", c.name), c.phone ? el("div", "Tel: " + c.phone) : null,
      c.address ? el("div", c.address, "muted") : null];
  }
  function bookingRows(v) {
    return rows([["Reference", v.reference, true],
      ["Passenger", v.passengerName], ["Phone", v.phoneMasked],
      ["Route", v.route], ["Stops", v.stops],
      ["Departure", v.departure + " (Sri Lankan time)"],
      ["Arrival", v.arrival ? v.arrival + " (Sri Lankan time)" : null],
      ["Bus", v.bus],
      [v.cancelled ? "Seats (released)" : "Seats", v.seats]]);
  }
  function moneyRows(v) {
    return rows([["Fare", v.fare], ["Total", v.total, true],
      ["Received", v.received], ["Balance due", v.balance, true],
      ["Payment", v.paymentState]]);
  }
  function refundRows(v) {
    return v.refund ? rows([["Refund due", v.refund.owedTotal],
      ["Returned so far", v.refund.returned],
      ["Still owed to you", v.refund.stillOwed, true],
      ["Refund status", v.refund.state]]) : null;
  }
  function snapshot(v) {
    return el("p", "Generated " + v.generatedAt + " (Sri Lankan time). " +
      "This is a snapshot: open your link for the latest details.",
      "snapshot");
  }
  function render(v) {
    var main = document.getElementById("booking");
    main.textContent = "";
    var head = card(null, companyLines(v));
    main.appendChild(head);
    var status = el("div", v.status, "status " + (v.cancelled ? "bad" : "ok"));
    main.appendChild(status);
    if (v.cancelled) {
      main.appendChild(el("p", "This booking was cancelled and is not " +
        "valid for travel." + (v.seatsNote ? " " + v.seatsNote : "")));
    }
    main.appendChild(card("Your booking", [bookingRows(v)]));
    main.appendChild(card("Fare and payments", [moneyRows(v),
      v.payments.length ? el("h2", "Payments received") : null,
      v.payments.length ? (function () {
        var list = el("ul");
        v.payments.forEach(function (p, i) {
          var li = el("li", p.date + ": " + p.amount + " (" + p.method + ") ");
          li.appendChild(button("Print receipt " + p.receiptNo, function () {
            printDoc("receipt-" + i);
          }));
          list.appendChild(li);
        });
        return list;
      })() : el("p", "No payments have been recorded.", "muted")]));
    if (v.refund) {
      main.appendChild(card("Refund", [refundRows(v),
        v.refunds.length ? (function () {
          var list = el("ul");
          v.refunds.forEach(function (r) {
            list.appendChild(el("li", r.date + ": " + r.amount +
              " returned (" + r.method + ")"));
          });
          return list;
        })() : null]));
    }
    main.appendChild(card(null, [
      button("Print or save confirmation", function () {
        printDoc("confirmation");
      }, true),
      button("Refresh", load),
      el("p", "Updated " + v.generatedAt + " (Sri Lankan time). This page " +
        "only shows your booking: it does not take payments or make " +
        "changes. Link valid until " + v.linkExpires + ".", "muted"),
      v.company.footer ? el("p", v.company.footer, "muted") : null]));

    var docs = document.getElementById("docs");
    docs.textContent = "";
    var conf = el("section", null, "doc");
    conf.id = "confirmation";
    companyLines(v).forEach(function (x) { if (x) conf.appendChild(x); });
    conf.appendChild(el("div", v.cancelled ? "CANCELLED: not valid for travel"
      : "BOOKING CONFIRMATION: this is not a payment receipt", "label"));
    conf.appendChild(bookingRows(v));
    conf.appendChild(el("h2", "Fare and payments"));
    conf.appendChild(moneyRows(v));
    var rr = refundRows(v);
    if (rr) { conf.appendChild(el("h2", "Refund")); conf.appendChild(rr); }
    conf.appendChild(snapshot(v));
    docs.appendChild(conf);
    v.payments.forEach(function (p, i) {
      var d = el("section", null, "doc");
      d.id = "receipt-" + i;
      companyLines(v).forEach(function (x) { if (x) d.appendChild(x); });
      d.appendChild(el("div", "PAYMENT RECEIPT", "label"));
      d.appendChild(rows([["Receipt number", p.receiptNo, true],
        ["Date received", p.date + " (Sri Lankan time)"],
        ["Amount received", p.amount, true], ["Method", p.method],
        ["Booking reference", v.reference], ["Passenger", v.passengerName],
        ["Route", v.route],
        ["Departure", v.departure + " (Sri Lankan time)"],
        ["Balance after this payment", p.balanceAfter]]));
      if (v.cancelled) {
        d.appendChild(el("p", "This booking was later cancelled. See the " +
          "booking page for refund details."));
      }
      d.appendChild(snapshot(v));
      docs.appendChild(d);
    });
  }
  function load() {
    if (!/^[A-Za-z0-9_-]{22}$/.test(token)) { show("invalid"); return; }
    show("loading");
    fetch(location.pathname, {method: "POST", cache: "no-store",
      credentials: "omit", referrerPolicy: "no-referrer",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({token: token})})
      .then(function (r) {
        if (r.status === 429) { show("busy"); return null; }
        if (!r.ok) { show("invalid"); return null; }
        return r.json();
      })
      .then(function (v) { if (v) { render(v); show("booking"); } })
      .catch(function () { show("offline"); });
  }
  document.querySelectorAll("[data-action=retry]").forEach(function (b) {
    b.addEventListener("click", load);
  });
  // Opening another link in the same tab changes only the "#..." part,
  // which does not reload the page: load that booking instead, and never
  // leave the previous booking on screen.
  window.addEventListener("hashchange", function () {
    token = decodeURIComponent((location.hash || "").slice(1));
    document.getElementById("booking").textContent = "";
    document.getElementById("docs").textContent = "";
    load();
  });
  load();
})();
`;

/**
 * The page.
 * @param {string} nonce Per-response CSP nonce.
 * @return {string} HTML.
 */
export function pageHtml(nonce: string): string {
  return `<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex, nofollow, noarchive">
<meta name="referrer" content="no-referrer">
<title>Your booking</title>
<style nonce="${nonce}">${STYLE}</style>
</head><body>
<main>
<section class="card" data-view="loading"><p>Loading your booking…</p></section>
<section class="card" data-view="invalid" hidden><h1>Link not valid</h1>
<p>This link is not valid, has expired or was replaced. Please contact the
bus company for your booking details.</p></section>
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
