/* Notification bell (every approver page) and the full notifications page (#/notifications/<filter>).
   Pending items come from management requests, project expenditure and project closure requests.
   Approve and reject call the same decide_* database functions as the Requests and Projects pages. */
(function () {
  var POLL_MS = 60000;
  var OVERDUE_BUSINESS_HOURS = 48;
  var KIND = { request: 'Request', expense: 'Expense', closure: 'Closure' };
  var cache = { items: [], read: {}, open: false, filter: 'pending', timer: null, loaded: false };

  function session() { return getSession() || {}; }
  function isApprover() { return hasRole(['admin', 'manager']); }

  // Counts weekday hours only, so weekends do not count toward the 48-hour escalation.
  function businessHoursSince(iso) {
    var end = Date.now(), hours = 0;
    for (var t = new Date(iso).getTime(); t < end; t += 3600000) {
      var day = new Date(t).getDay();
      if (day !== 0 && day !== 6) hours++;
    }
    return hours;
  }

  function waitText(iso) {
    var mins = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
    if (mins < 60) return mins + ' min';
    var hrs = Math.floor(mins / 60);
    if (hrs < 48) return hrs + ' h';
    return Math.floor(hrs / 24) + ' days';
  }

  function stateOf(status) {
    if (status === 'submitted' || status === 'pending') return 'pending';
    if (status === 'approved' || status === 'paid') return 'approved';
    if (status === 'rejected') return 'rejected';
    return 'other';
  }

  function makeItem(o) {
    o.overdue = o.state === 'pending' && businessHoursSince(o.at) >= OVERDUE_BUSINESS_HOURS;
    return o;
  }

  // Only the people who can decide an item see it as actionable. The submitter never can.
  function canAct(it) {
    var s = session();
    if (it.state !== 'pending' || it.own) return false;
    if (it.kind === 'request') return s.role === 'admin' || (s.role === 'manager' && it.required === 'manager');
    return s.role === 'admin' || s.role === 'manager';
  }

  function loadItems() {
    var s = session();
    if (!s.access_token) return Promise.resolve([]);
    return Promise.all([
      safeApi('management_requests', '?select=id,title,division_id,amount,requested_by,requested_by_user_id,required_role,status,decided_by,decided_at,created_at&order=created_at.desc&limit=100'),
      safeApi('project_expenses', '?select=id,project_id,description,amount,requested_by,requested_by_user_id,status,decided_by,decided_at,created_at&order=created_at.desc&limit=100'),
      safeApi('project_closure_requests', '?select=id,project_id,submitted_by,submitted_by_user_id,expenditure_total,status,decided_by,decided_at,submitted_at&order=submitted_at.desc&limit=100'),
      safeApi('projects', '?select=id,name,division_id'),
      safeApi('divisions', '?select=id,name'),
      safeApi('notification_reads', '?select=item_key')
    ]).then(function (r) {
      var projects = {}, divs = {}, me = s.user_id, items = [];
      (r[3] || []).forEach(function (p) { projects[p.id] = p; });
      (r[4] || []).forEach(function (d) { divs[d.id] = d.name; });
      cache.read = {};
      (r[5] || []).forEach(function (x) { cache.read[x.item_key] = true; });

      (r[0] || []).forEach(function (q) {
        items.push(makeItem({ key: 'req:' + q.id, kind: 'request', ref: q.id, title: q.title,
          who: q.requested_by, dept: divs[q.division_id] || '—', amount: q.amount,
          state: stateOf(q.status), at: q.created_at, decidedAt: q.decided_at, decidedBy: q.decided_by,
          own: !!me && q.requested_by_user_id === me, required: q.required_role, href: '#/requests' }));
      });
      (r[1] || []).forEach(function (x) {
        var p = projects[x.project_id] || {};
        items.push(makeItem({ key: 'exp:' + x.id, kind: 'expense', ref: String(x.id),
          title: x.description + ' (' + (p.name || x.project_id) + ')', who: x.requested_by,
          dept: divs[p.division_id] || '—', amount: x.amount, state: stateOf(x.status), at: x.created_at,
          decidedAt: x.decided_at, decidedBy: x.decided_by, own: !!me && x.requested_by_user_id === me,
          href: '#/project/' + encodeURIComponent(x.project_id) }));
      });
      (r[2] || []).forEach(function (x) {
        var p = projects[x.project_id] || {};
        items.push(makeItem({ key: 'clo:' + x.id, kind: 'closure', ref: String(x.id),
          title: 'Project closure: ' + (p.name || x.project_id), who: x.submitted_by,
          dept: divs[p.division_id] || '—', amount: x.expenditure_total, state: stateOf(x.status),
          at: x.submitted_at, decidedAt: x.decided_at, decidedBy: x.decided_by,
          own: !!me && x.submitted_by_user_id === me, href: '#/project/' + encodeURIComponent(x.project_id) }));
      });
      items.sort(function (a, b) { return new Date(b.at) - new Date(a.at); });
      return items;
    });
  }

  function loadAll() {
    return loadItems().then(function (items) {
      cache.items = items;
      cache.loaded = true;
      renderBadge();
      if (document.getElementById('ntfList')) paintPage();
      return items;
    });
  }

  function markRead(keys) {
    var fresh = keys.filter(function (k) { return !cache.read[k]; });
    var s = session();
    if (!fresh.length || !s.access_token) return;
    fresh.forEach(function (k) { cache.read[k] = true; });
    renderBadge();
    api('notification_reads', '?on_conflict=user_id,item_key', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'Prefer': 'resolution=merge-duplicates,return=minimal' },
      body: JSON.stringify(fresh.map(function (k) { return { user_id: s.user_id, item_key: k, read_at: new Date().toISOString() }; }))
    }).catch(function () {
      fresh.forEach(function (k) { delete cache.read[k]; });
      renderBadge();
    });
  }

  function actionableItems() { return cache.items.filter(canAct); }

  function badgeCount() {
    return actionableItems().filter(function (it) { return !cache.read[it.key]; }).length;
  }

  function rowHtml(it) {
    var actionable = canAct(it), k = esc(it.key);
    var cls = 'nitem' + (it.state === 'pending' ? ' pend' : '') + (it.overdue ? ' od' : '');
    var status = it.state === 'pending' ? 'waiting ' + waitText(it.at) :
      (it.state === 'approved' ? 'Approved' : 'Rejected') +
      (it.decidedAt ? ' ' + new Date(it.decidedAt).toLocaleDateString('en-GB') : '') +
      (it.decidedBy ? ' by ' + esc(it.decidedBy) : '');
    var acts = '';
    if (actionable) {
      acts += '<button class="btn p sm" data-nact="approve" data-key="' + k + '">Approve</button>' +
        '<button class="btn o sm" data-nact="reject-open" data-key="' + k + '">Reject</button>';
    } else if (it.own && it.state === 'pending') {
      acts += '<span class="mut">Your submission, waiting for another approver</span>';
    }
    acts += '<a class="btn o sm" href="' + esc(it.href) + '" data-nact="view" data-key="' + k + '">View details</a>';
    var rejectForm = actionable ?
      '<div class="nrj" hidden><textarea class="nrj-in" rows="2" placeholder="Reason for rejecting (required)"></textarea>' +
      '<div class="acts"><button class="btn sm nrj-go" data-nact="reject-confirm" data-key="' + k + '">Confirm reject</button>' +
      '<button class="btn o sm" data-nact="reject-cancel" data-key="' + k + '">Cancel</button></div></div>' : '';
    return '<div class="' + cls + '" data-item="' + k + '">' +
      '<strong>' + esc(it.title) + '</strong>' +
      '<div class="meta">' + KIND[it.kind] + ' · ' + esc(it.who || '—') + ' · ' + esc(it.dept) +
      ' · ZMW ' + zmw(it.amount) + ' · ' + status + (it.overdue ? ' · <span class="od-txt">Overdue</span>' : '') + '</div>' +
      '<div class="acts">' + acts + '</div>' + rejectForm +
      '<div class="nerr" role="alert"></div></div>';
  }

  function renderBadge() {
    var b = document.getElementById('bellCnt'), btn = document.getElementById('bellBtn');
    if (!b) return;
    var n = badgeCount();
    b.textContent = n > 99 ? '99+' : String(n);
    b.hidden = n === 0;
    if (btn) btn.setAttribute('aria-label', 'Notifications, ' + n + ' unread');
    renderPanel();
  }

  function renderPanel() {
    var p = document.getElementById('bellPanel');
    if (!p) return;
    p.hidden = !cache.open;
    if (!cache.open || p.querySelector('.nrj:not([hidden])')) return; // keep a rejection reason being typed
    var list = actionableItems().slice(0, 10);
    p.innerHTML = '<div class="bhead"><strong>Waiting for your approval</strong></div>' +
      (list.length ? list.map(rowHtml).join('') : '<p class="mut">Nothing is waiting for your approval.</p>') +
      '<a class="btn o sm" href="#/notifications/pending" data-nact="view-all">View all</a>';
    markRead(list.map(function (it) { return it.key; }));
  }

  function setBusy(row, on) {
    row.querySelectorAll('button').forEach(function (b) { b.disabled = on; });
  }

  function setErr(row, msg) {
    var e = row.querySelector('.nerr');
    if (e) e.textContent = msg;
  }

  function decide(it, decision, comment) {
    var fn = it.kind === 'request' ? 'decide_management_request' :
      it.kind === 'expense' ? 'decide_project_expense' : 'decide_project_closure';
    var id = it.kind === 'request' ? it.ref : Number(it.ref);
    return rpc(fn, { p_id: id, p_decision: decision, p_comment: comment || null });
  }

  function overrideExpense(it, row) {
    if (session().role !== 'admin') {
      setBusy(row, false);
      return setErr(row, 'This expenditure would exceed the project budget. Raise the budget first, or ask an admin to approve it with a budget override.');
    }
    var reason = prompt('This expenditure exceeds the project budget. Enter the written reason for the override (at least 10 characters):', '');
    if (reason === null) return setBusy(row, false);
    reason = reason.trim();
    if (reason.length < 10) {
      setBusy(row, false);
      return setErr(row, 'A budget override needs a reason of at least 10 characters.');
    }
    return rpc('admin_override_expense', { p_id: Number(it.ref), p_reason: reason }).then(function () {
      return loadAll();
    }).catch(function (err) {
      setBusy(row, false);
      setErr(row, err.message || 'Could not save the override.');
    });
  }

  function decideItem(it, row, decision, comment) {
    setBusy(row, true);
    decide(it, decision, comment).then(function () {
      return loadAll();
    }).catch(function (err) {
      if (it.kind === 'expense' && decision === 'approved' && /would exceed the project budget/.test(err.message || '')) {
        return overrideExpense(it, row);
      }
      setBusy(row, false);
      setErr(row, err.message || 'Could not save the decision.');
    });
  }

  function paintPage() {
    var f = cache.filter, el = document.getElementById('ntfList'), tabs = document.getElementById('ntfTabs');
    var sets = {
      pending: cache.items.filter(function (it) { return it.state === 'pending'; }),
      overdue: cache.items.filter(function (it) { return it.overdue; }),
      approved: cache.items.filter(function (it) { return it.state === 'approved'; }),
      rejected: cache.items.filter(function (it) { return it.state === 'rejected'; })
    };
    var list = sets[f] || [];
    if (tabs) {
      tabs.innerHTML = [['pending', 'Pending'], ['approved', 'Approved'], ['rejected', 'Rejected'], ['overdue', 'Overdue']].map(function (t) {
        return '<a class="btn ' + (t[0] === f ? 'p' : 'o') + ' sm" href="#/notifications/' + t[0] + '">' + t[1] + ' (' + sets[t[0]].length + ')</a>';
      }).join(' ');
    }
    if (el) {
      el.innerHTML = list.length ? list.map(rowHtml).join('') : '<div class="empty">Nothing here.</div>';
      if (f === 'pending' || f === 'overdue') markRead(list.filter(canAct).map(function (it) { return it.key; }));
    }
  }

  window.notificationsPage = function (filter) {
    cache.filter = filter || 'pending';
    if (!isApprover()) {
      shell('ntf', '<div class="empty" style="padding-top:60px">Notifications are for managers and administrators.</div>', '');
      return;
    }
    shell('ntf', '<div class="box" style="margin-top:24px"><div class="fbar" id="ntfTabs"></div><div id="ntfList"><div class="empty">Loading...</div></div></div>', '');
    loadAll();
  };

  // Called after every route render, because each page redraws the top bar.
  window.mountBell = function () {
    var header = document.querySelector('header.top');
    if (!header) return;
    var old = document.getElementById('bellWrap');
    if (old) old.remove();
    if (!isApprover() || !session().access_token) return;

    var wrap = document.createElement('div');
    wrap.className = 'bell';
    wrap.id = 'bellWrap';
    wrap.innerHTML = '<button class="bellbtn" id="bellBtn" type="button" aria-haspopup="true" aria-expanded="false" aria-label="Notifications">' +
      '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">' +
      '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.7 21a2 2 0 0 1-3.4 0"/></svg>' +
      '<span class="bdg" id="bellCnt" hidden>0</span></button>' +
      '<div class="bpanel" id="bellPanel" hidden></div>';
    var ref = header.querySelector('details.acct') || header.querySelector('a.link');
    header.insertBefore(wrap, ref || null);

    renderBadge();
    if (!cache.loaded) loadAll();
    if (!cache.timer) {
      cache.timer = setInterval(function () {
        if (document.visibilityState !== 'hidden') loadAll();
      }, POLL_MS);
    }
  };

  document.addEventListener('click', function (e) {
    var t = e.target;
    if (!t.closest) return;
    if (t.closest('#bellBtn')) {
      cache.open = !cache.open;
      document.getElementById('bellBtn').setAttribute('aria-expanded', String(cache.open));
      renderPanel();
      return;
    }
    if (cache.open && !t.closest('#bellWrap')) {
      cache.open = false;
      renderPanel();
    }
    var btn = t.closest('[data-nact]');
    if (!btn) return;
    var act = btn.dataset.nact, row = btn.closest('[data-item]');
    if (!row) return;
    var it = cache.items.filter(function (x) { return x.key === row.dataset.item; })[0];
    if (!it) return;
    if (act === 'view') { markRead([it.key]); return; }
    if (act === 'view-all') { cache.open = false; return; }
    if (act === 'reject-open') {
      var form = row.querySelector('.nrj');
      if (form) { form.hidden = false; form.querySelector('textarea').focus(); }
      return;
    }
    if (act === 'reject-cancel') { row.querySelector('.nrj').hidden = true; return; }
    if (act === 'approve') { decideItem(it, row, 'approved', ''); return; }
    if (act === 'reject-confirm') {
      var reason = row.querySelector('.nrj-in').value.trim();
      if (!reason) { setErr(row, 'Enter a reason for rejecting.'); return; }
      decideItem(it, row, 'rejected', reason);
    }
  });

  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && cache.open) { cache.open = false; renderPanel(); }
  });
  window.addEventListener('hashchange', function () { cache.open = false; });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'visible' && cache.loaded) loadAll();
  });
})();
