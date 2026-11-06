// Progressive enhancement only: every page works without this file.
(function () {
  'use strict';

  // filters submit on change
  document.querySelectorAll('select[data-autosubmit]').forEach(function (s) {
    s.addEventListener('change', function () { s.form.submit(); });
  });

  // confirmation for destructive / irreversible actions
  document.querySelectorAll('form[data-confirm]').forEach(function (f) {
    f.addEventListener('submit', function (e) {
      if (!window.confirm(f.getAttribute('data-confirm'))) e.preventDefault();
    });
  });

  // send the browser's UTC offset with datetime-local fields
  document.querySelectorAll('input[data-tz]').forEach(function (i) {
    i.value = String(new Date().getTimezoneOffset());
  });

  // tournament form: venues depend on the community
  var cs = document.querySelector('select[data-community-switch]');
  if (cs) {
    cs.addEventListener('change', function () {
      var slug = cs.options[cs.selectedIndex].getAttribute('data-slug');
      window.location.href = '/tournaments/new?community=' + encodeURIComponent(slug);
    });
  }

  // report form: show what each result would do to my rating
  var form = document.querySelector('form[data-elo-preview]');
  if (form) {
    var opp = form.querySelector('[data-opponent]');
    var out = form.querySelector('[data-preview-out]');
    var fmt = function (n) { return n > 0 ? '+' + n : n < 0 ? '−' + Math.abs(n) : '0'; };
    var update = function () {
      if (!opp.value) { out.textContent = 'Choose an opponent to see the rating change.'; return; }
      fetch('/api/elo/preview?opponent=' + encodeURIComponent(opp.value), { credentials: 'same-origin' })
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (p) {
          if (!p) return;
          out.textContent = 'Win ' + fmt(p.win) + ' · draw ' + fmt(p.draw) + ' · loss ' + fmt(p.loss)
            + '  (your ' + p.rating + ' vs ' + p.opponent + ', expected score ' + Math.round(p.expected * 100) + '%, K ' + p.k + ')';
        });
    };
    opp.addEventListener('change', update);
    if (opp.value) update();

    // keep crowns consistent with the chosen result
    var my = form.querySelector('[name=my_crowns]');
    var op = form.querySelector('[name=opp_crowns]');
    form.querySelectorAll('[name=outcome]').forEach(function (r) {
      r.addEventListener('change', function () {
        if (r.value === 'win' && +my.value <= +op.value) { my.value = String(Math.min(3, +op.value + 1)); }
        if (r.value === 'loss' && +op.value <= +my.value) { op.value = String(Math.min(3, +my.value + 1)); }
        if (r.value === 'draw') { op.value = my.value; }
      });
    });
  }

  // deck builder: count, average elixir, 8-card and one-champion limits
  var deck = document.querySelector('form[data-deck]');
  if (deck) {
    var boxes = Array.prototype.slice.call(deck.querySelectorAll('input[name=cards]'));
    var count = deck.querySelector('[data-count]');
    var avg = deck.querySelector('[data-avg]');
    var meter = deck.querySelector('.deck-meter');
    var refresh = function () {
      var on = boxes.filter(function (b) { return b.checked; });
      var costs = on.map(function (b) { return b.getAttribute('data-cost'); }).filter(Boolean).map(Number);
      var champ = on.some(function (b) { return b.getAttribute('data-champion') === '1'; });
      count.textContent = on.length;
      avg.textContent = costs.length ? (costs.reduce(function (a, b) { return a + b; }, 0) / costs.length).toFixed(1) : '–';
      meter.classList.toggle('full', on.length === 8);
      boxes.forEach(function (b) {
        var block = !b.checked && (on.length >= 8 || (champ && b.getAttribute('data-champion') === '1'));
        b.disabled = block;
        b.parentNode.classList.toggle('disabled', block);
      });
    };
    boxes.forEach(function (b) { b.addEventListener('change', refresh); });
    refresh();
  }
})();
