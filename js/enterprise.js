/* Trimeldal Ventures Limited — Enterprise Modules (Company Dashboard, Shareholders, Company Finance, Divisions, Projects, Mobile Money, Company Reports) */
(function () {
  function fetchEnterpriseData() {
    return Promise.all([
      safeApi('shareholders', '?select=*&order=ownership_pct.desc'),
      safeApi('shareholder_transactions', '?select=*&order=tx_date.desc,id.desc'),
      safeApi('divisions', '?select=*&order=name.asc'),
      safeApi('division_budgets', '?select=*&order=period.desc'),
      safeApi('company_transactions', '?select=*&order=tx_date.desc,id.desc'),
      safeApi('assets_liabilities', '?select=*&order=acquired_on.desc,id.desc'),
      safeApi('projects', '?select=*&order=due_date.asc'),
      safeApi('project_tasks', '?select=*&order=due_date.asc'),
      safeApi('mobile_money_wallets', '?select=*&order=id.asc'),
      safeApi('mobile_money_reconciliations', '?select=*&order=rec_date.desc,id.desc'),
      safeApi('loans', '?select=*'),
      safeApi('repayments', '?select=*'),
      safeApi('cashbook_entries', '?select=*'),
      safeApi('project_expenses', '?select=*'),
      safeApi('management_requests', '?select=*')
    ]).then(function (r) {
      var sh = r[0] || [], shtx = r[1] || [], divs = r[2] || [], bgs = r[3] || [], ctx = r[4] || [], al = r[5] || [],
          prj = r[6] || [], tsk = r[7] || [], mmw = r[8] || [], mmr = r[9] || [],
          loans = r[10] || [], reps = r[11] || [], cb = r[12] || [], pexp = r[13] || [], reqs = r[14] || [];

      var today = isod(new Date());
      var loansCalc = calc({ clients: [], loans: loans, repayments: reps, collateral: [], targets: [] });
      var loansRev = loansCalc.L.filter(function (x) { return x.st !== 'rejected' && x.st !== 'draft'; })
        .reduce(function (a, x) { return a + x.interest + x.pen; }, 0);
      var loansCollected = reps.reduce(function (a, x) { return a + Number(x.amount || 0); }, 0);
      var loansCashNet = cb.reduce(function (a, x) { return a + Number(x.amount || 0); }, 0);
      var pendingLoans = loans.filter(function (l) { return l.status === 'submitted' || l.status === 'assessed'; }).length;

      var totalCap = shtx.filter(function (t) { return t.tx_type === 'share_capital'; }).reduce(function (a, t) { return a + Number(t.amount || 0); }, 0);
      var totalShLoans = shtx.reduce(function (a, t) {
        return a + (t.tx_type === 'shareholder_loan' ? Number(t.amount || 0) : t.tx_type === 'loan_repayment' ? -Number(t.amount || 0) : 0);
      }, 0);

      var shSummary = sh.map(function (s) {
        var cap = shtx.filter(function (t) { return t.shareholder_id === s.id && t.tx_type === 'share_capital'; }).reduce(function (a, t) { return a + Number(t.amount || 0); }, 0);
        var ln = shtx.filter(function (t) { return t.shareholder_id === s.id; }).reduce(function (a, t) {
          return a + (t.tx_type === 'shareholder_loan' ? Number(t.amount || 0) : t.tx_type === 'loan_repayment' ? -Number(t.amount || 0) : 0);
        }, 0);
        var div = shtx.filter(function (t) { return t.shareholder_id === s.id && t.tx_type === 'dividend'; }).reduce(function (a, t) { return a + Number(t.amount || 0); }, 0);
        var fPct = totalCap > 0 ? Math.round((cap / totalCap) * 10000) / 100 : 0;
        return Object.assign({}, s, { cap: cap, funding_pct: fPct, loan_bal: ln, dividends: div });
      });

      var divPerf = divs.map(function (dv) {
        var inc = ctx.filter(function (x) { return x.division_id === dv.id && x.category === 'income' && x.status !== 'cancelled'; }).reduce(function (a, x) { return a + Number(x.amount || 0); }, 0);
        var exp = ctx.filter(function (x) { return x.division_id === dv.id && x.category === 'expense' && x.status !== 'cancelled'; }).reduce(function (a, x) { return a + Number(x.amount || 0); }, 0);
        if (dv.id === 'financial') inc += loansRev;
        var projExp = pexp.filter(function (e) {
          if (e.status !== 'paid') return false;
          var pr = prj.filter(function (p) { return p.id === e.project_id; })[0];
          return pr && pr.division_id === dv.id;
        }).reduce(function (a, e) { return a + Number(e.amount || 0); }, 0);
        exp += projExp;
        var bIncome = bgs.filter(function (b) { return b.division_id === dv.id; }).reduce(function (a, b) { return a + Number(b.budget_income || 0); }, 0);
        var bExpense = bgs.filter(function (b) { return b.division_id === dv.id; }).reduce(function (a, b) { return a + Number(b.budget_expense || 0); }, 0);
        var pCount = prj.filter(function (p) { return p.division_id === dv.id; }).length;
        var openDv = prj.filter(function (p) { return p.division_id === dv.id && p.status !== 'completed'; });
        var pBudget = openDv.reduce(function (a, p) { return a + Number(p.budget || 0); }, 0);
        var pPaid = openDv.reduce(function (a, p) { return a + Number(p.actual_spend || 0); }, 0);
        return Object.assign({}, dv, { income: inc, expense: exp, net: inc - exp, budget_income: bIncome, budget_expense: bExpense, projects_count: pCount, project_budget: pBudget, project_paid: pPaid });
      });

      var totalRev = divPerf.reduce(function (a, d) { return a + d.income; }, 0);
      var totalExp = divPerf.reduce(function (a, d) { return a + d.expense; }, 0);
      var delayedPrj = prj.filter(function (p) { return p.status !== 'completed' && p.due_date && p.due_date < today; });

      var sum = function (list, key) { return list.reduce(function (a, x) { return a + Number(x[key] || 0); }, 0); };
      var openPrj = prj.filter(function (p) { return p.status !== 'completed'; });
      var pendingExp = pexp.filter(function (e) { return e.status === 'pending'; });
      var plan = {
        count: openPrj.length,
        budget: sum(openPrj, 'budget'),
        paid: sum(openPrj, 'actual_spend'),
        noBudget: openPrj.filter(function (p) { return Number(p.budget || 0) <= 0; }).length,
        committed: sum(pexp.filter(function (e) { return e.status === 'approved'; }), 'amount'),
        pendingExpCount: pendingExp.length,
        pendingExpTotal: sum(pendingExp, 'amount')
      };
      plan.remaining = Math.max(plan.budget - plan.paid, 0);
      var reqCount = function (s) { return reqs.filter(function (q) { return q.status === s; }).length; };
      var requests = { approved: reqCount('approved'), rejected: reqCount('rejected'), pending: reqCount('submitted') };

      return {
        sh: shSummary, shtx: shtx, divs: divs, divPerf: divPerf, bgs: bgs, ctx: ctx, al: al,
        prj: prj, tsk: tsk, mmw: mmw, mmr: mmr, loans: loans, reps: reps, cb: cb, plan: plan, requests: requests,
        loansRev: loansRev, loansCollected: loansCollected, loansCashNet: loansCashNet, pendingLoans: pendingLoans,
        totalCap: totalCap, totalShLoans: totalShLoans, totalRev: totalRev, totalExp: totalExp, netProfit: totalRev - totalExp,
        delayedPrj: delayedPrj, today: today
      };
    });
  }

  /* Budget utilisation: projects at 80% of budget warn, at 100% they are over budget. */
  function budgetAlerts(prj) {
    var over = prj.filter(function (p) { return Number(p.budget) > 0 && Number(p.actual_spend) >= Number(p.budget); });
    var warn = prj.filter(function (p) { return Number(p.budget) > 0 && Number(p.actual_spend) >= 0.8 * Number(p.budget) && Number(p.actual_spend) < Number(p.budget); });
    return { over: over, warn: warn };
  }

  /* ---------- 1. Central Company Management Dashboard (#/company) ---------- */
  window.companyOverview = function () {
    shell('c', '<div class="empty" style="padding-top:60px">Loading company overview...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">TRIMELDAL VENTURES LIMITED</div><h1>Company Overview.</h1><p>Consolidated capital, shareholders, business divisions, P&amp;L and projects across Trimeldal Ventures Limited.</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main');
      var ongoing = d.prj.filter(function (p) { return p.status !== 'completed'; }).length;
      var completed = d.prj.filter(function (p) { return p.status === 'completed'; }).length;
      var pendingComms = d.ctx.filter(function (x) { return x.category === 'commitment' && x.status === 'pending'; }).length;
      var K = [
        ['Share Capital (ZMW)', zmw(d.totalCap), ''],
        ['Company Revenue (ZMW)', zmw(d.totalRev), ''],
        ['Operating Expenses (ZMW)', zmw(d.totalExp), ''],
        ['Net Profit / Loss (ZMW)', zmw(d.netProfit), d.netProfit < 0 ? ' warn' : '']
      ];
      var divRows = d.divPerf.map(function (dv) {
        var href = dv.id === 'corporate' ? '#/finance' : '#/w/' + dv.id;
        return ['<a href="' + href + '" style="font-weight:700;color:var(--plum)">' + esc(dv.name) + '</a>', esc(dv.manager_name || '—'), zmw(dv.budget_income), zmw(dv.income), zmw(dv.expense), '<strong>' + zmw(dv.net) + '</strong>', String(dv.projects_count), zmw(dv.project_budget), zmw(dv.project_paid)];
      });
      var shRows = d.sh.map(function (s) {
        return [esc(s.full_name), s.ownership_pct + '%', zmw(s.cap), s.funding_pct + '%', zmw(s.loan_bal)];
      });
      var alertItems = [];
      if (d.delayedPrj.length) alertItems.push('<span class="pillst o">' + d.delayedPrj.length + ' delayed project(s)</span>');
      var bud = budgetAlerts(d.prj);
      if (bud.over.length) alertItems.push('<span class="pillst o">' + bud.over.length + ' project(s) over budget</span>');
      if (bud.warn.length) alertItems.push('<span class="pillst c">' + bud.warn.length + ' project(s) at 80%+ of budget</span>');
      if (d.pendingLoans) alertItems.push('<span class="pillst">' + d.pendingLoans + ' loan approval(s) pending</span>');
      if (pendingComms) alertItems.push('<span class="pillst c">' + pendingComms + ' financial commitment(s) pending</span>');
      if (d.plan.pendingExpCount) alertItems.push('<span class="pillst c">' + d.plan.pendingExpCount + ' project expense(s) pending approval (ZMW ' + zmw(d.plan.pendingExpTotal) + ')</span>');
      if (d.plan.noBudget) alertItems.push('<span class="pillst">' + d.plan.noBudget + ' open project(s) with no budget set</span>');

      m.innerHTML =
        '<div class="kpis">' + K.map(function (k, i) { return '<div class="kpi' + k[2] + '" style="animation-delay:' + (i * 60) + 'ms"><div class="l">' + k[0] + '</div><div class="v">' + k[1] + '</div></div>'; }).join('') + '</div>' +
        '<div class="dash"><section class="box"><div class="bh"><h2>Business Division Performance</h2><a href="#/reports">Company Reports</a></div>' +
        table([['Division'], ['Manager'], ['Budget Inc.', 1], ['Actual Inc.', 1], ['Expenses', 1], ['Net P&amp;L', 1], ['Projects', 1], ['Project Budget', 1], ['Project Paid', 1]], divRows, 'No divisions configured.') +
        '<div class="ql"><h3>Shareholder Ownership vs Capital Contributed</h3>' +
        table([['Shareholder'], ['Ownership %', 1], ['Capital (ZMW)', 1], ['Funding %', 1], ['Sh. Loans', 1]], shRows, 'No shareholders.') +
        '<p style="margin:8px 0 0"><a href="#/shareholders" style="font-weight:700;color:var(--plum)">Manage Shareholders &amp; Statements →</a></p></div></section>' +
        '<aside class="box"><h2 style="margin-bottom:14px">Executive Snapshot</h2>' +
        '<p class="mut" style="margin-bottom:8px">Shareholder Loans: <strong>ZMW ' + zmw(d.totalShLoans) + '</strong></p>' +
        '<p class="mut" style="margin-bottom:8px">Cash in all accounts: <strong>ZMW ' + zmw(d.loansCashNet) + '</strong></p>' +
        '<p class="mut" style="margin-bottom:8px">Projects: <strong>' + ongoing + ' ongoing</strong> · <strong>' + completed + ' completed</strong></p>' +
        '<div class="dsec">Planned Project Funding</div>' +
        '<p class="mut" style="margin-bottom:6px">Budget for ' + d.plan.count + ' open project(s): <strong>ZMW ' + zmw(d.plan.budget) + '</strong></p>' +
        '<p class="mut" style="margin-bottom:6px">Paid to date: <strong>ZMW ' + zmw(d.plan.paid) + '</strong></p>' +
        '<p class="mut" style="margin-bottom:6px">Approved, not yet paid: <strong>ZMW ' + zmw(d.plan.committed) + '</strong></p>' +
        '<p class="mut" style="margin-bottom:14px">Still needed (budget less paid): <strong>ZMW ' + zmw(d.plan.remaining) + '</strong></p>' +
        '<div class="dsec">Requests</div>' +
        '<p class="mut" style="margin-bottom:14px">Approved: <strong>' + d.requests.approved + '</strong> · Rejected: <strong>' + d.requests.rejected + '</strong> · Awaiting decision: <strong>' + d.requests.pending + '</strong></p>' +
        '<div class="dsec">Attention &amp; Approvals</div>' +
        (alertItems.length ? '<div style="display:flex;flex-wrap:wrap;gap:8px;margin-bottom:16px">' + alertItems.join('') + '</div>' : '<p class="mut">All projects and approvals on track.</p>') +
        '<div class="ql"><h3>Quick Links</h3>' +
        '<a href="#/w/financial">Trimeldal Loans</a>' +
        '<a href="#/shareholders">Shareholders (60/20/20)</a>' +
        '<a href="#/finance">Company Accounting &amp; Mobile Money</a>' +
        '<a href="#/projects">Projects &amp; Tasks</a>' +
        '<a href="#/reports">Company Reports (PDF / Excel)</a></div></aside></div>';
    });
  };

  /* ---------- 2. Shareholder Management (#/shareholders) ---------- */
  window.shareholdersPage = function () {
    var admin = hasRole(['admin']);
    shell('sh', '<div class="empty" style="padding-top:60px">Loading shareholders...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">GOVERNANCE</div><h1>Shareholders.</h1><p>Agreed ownership (60% / 20% / 20%) tracked separately from actual capital contributions and shareholder loans.</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main');
      var rows = d.sh.map(function (s) {
        return ['<strong>' + esc(s.full_name) + '</strong>', s.ownership_pct + '%', zmw(s.cap), s.funding_pct + '%', zmw(s.loan_bal), zmw(s.dividends), '<button class="btn o sm" data-shs="' + esc(s.id) + '">Statement</button>'];
      });
      var txRows = d.shtx.map(function (t) {
        var nm = (d.sh.filter(function (s) { return s.id === t.shareholder_id; })[0] || {}).full_name || t.shareholder_id;
        return [fd(t.tx_date), esc(nm), statusBadge(t.tx_type), zmw(t.amount), esc(t.method), esc(t.reference || '—'), esc(t.notes || '—')];
      });
      m.innerHTML =
        '<div class="kpis" style="grid-template-columns:repeat(3,1fr)">' +
        '<div class="kpi"><div class="l">Total Share Capital (ZMW)</div><div class="v">' + zmw(d.totalCap) + '</div></div>' +
        '<div class="kpi"><div class="l">Shareholder Loans (ZMW)</div><div class="v">' + zmw(d.totalShLoans) + '</div></div>' +
        '<div class="kpi"><div class="l">Registered Shareholders</div><div class="v">' + d.sh.length + '</div></div></div>' +
        '<div class="box" style="margin-bottom:20px"><div class="fbar"><h2 style="margin:0">Ownership vs Funding Structure</h2><div class="sp"></div>' +
        (admin ? '<button class="btn p sm" id="shadd">+ Record Contribution / Loan</button>' : '') + '</div>' +
        table([['Shareholder'], ['Agreed Ownership %', 1], ['Capital Contributed (ZMW)', 1], ['Actual Funding %', 1], ['Shareholder Loan (ZMW)', 1], ['Dividends (ZMW)', 1], ['Statement']], rows, 'No shareholders.') +
        '</div><div class="box"><h2 style="margin-bottom:14px">Contribution &amp; Loan History</h2>' +
        table([['Date'], ['Shareholder'], ['Type'], ['Amount (ZMW)', 1], ['Method'], ['Reference'], ['Notes']], txRows, 'No shareholder contributions or loans recorded yet.') +
        '</div><dialog id="shd"></dialog>';

      if ($('#shadd')) $('#shadd').onclick = function () {
        var dl = $('#shd');
        dl.innerHTML = '<form method="dialog" id="shf"><h2>Record Shareholder Transaction</h2>' +
          '<label for="shs">Shareholder</label><select class="in" id="shs">' + d.sh.map(function (s) { return '<option value="' + esc(s.id) + '">' + esc(s.full_name) + ' (' + s.ownership_pct + '%)</option>'; }).join('') + '</select>' +
          '<label for="sht">Transaction Type</label><select class="in" id="sht"><option value="share_capital">Share Capital Contribution</option><option value="shareholder_loan">Shareholder Loan (To Company)</option><option value="loan_repayment">Shareholder Loan Repayment</option><option value="dividend">Dividend Payout</option></select>' +
          '<label for="sha">Amount (ZMW)</label><input class="in" id="sha" type="number" min="0.01" step="0.01" required>' +
          '<label for="shdt">Date</label><input class="in" id="shdt" type="date" required value="' + isod(new Date()) + '">' +
          '<label for="shm">Method</label><select class="in" id="shm"><option>Bank Transfer</option><option>Cash</option><option>Mobile Money</option></select>' +
          '<label for="shr">Reference</label><input class="in" id="shr" placeholder="Bank ref / receipt">' +
          '<label for="shn">Notes</label><input class="in" id="shn" placeholder="Capital injection / working capital">' +
          '<div id="she" style="color:#B3261E;font-size:14px;min-height:20px;margin-bottom:8px"></div>' +
          '<div class="dacts"><button class="btn o" type="button" id="shx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
        $('#shx').onclick = function () { dl.close(); };
        $('#shf').addEventListener('submit', function (ev) {
          ev.preventDefault();
          api('shareholder_transactions', '', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' },
            body: JSON.stringify({ shareholder_id: $('#shs').value, tx_type: $('#sht').value, amount: +$('#sha').value, tx_date: $('#shdt').value, method: $('#shm').value, reference: $('#shr').value.trim() || null, notes: $('#shn').value.trim() || null, recorded_by: USER })
          }).then(function () { dl.close(); shareholdersPage(); }).catch(function (e) { $('#she').textContent = e.message; });
        });
        dl.showModal();
      };

      m.querySelectorAll('[data-shs]').forEach(function (b) {
        b.onclick = function () {
          var s = d.sh.filter(function (x) { return x.id === b.dataset.shs; })[0];
          if (!s) return;
          var list = d.shtx.filter(function (t) { return t.shareholder_id === s.id; });
          printHTML('Shareholder Statement - ' + s.full_name,
            '<h1>Trimeldal Ventures Limited — Shareholder Statement</h1><p class="mut">' + esc(s.full_name) + ' · Agreed Ownership: ' + s.ownership_pct + '% · Actual Funding Share: ' + s.funding_pct + '%</p>' +
            '<table><tr><th>Share Capital Contributed</th><td>ZMW ' + zmw(s.cap) + '</td><th>Shareholder Loan Balance</th><td>ZMW ' + zmw(s.loan_bal) + '</td></tr></table>' +
            table([['Date'], ['Type'], ['Amount (ZMW)', 1], ['Method'], ['Reference'], ['Notes']], list.map(function (t) { return [fd(t.tx_date), esc(t.tx_type), zmw(t.amount), esc(t.method), esc(t.reference || '—'), esc(t.notes || '—')]; }), 'No contributions or loans recorded.'));
        };
      });
    });
  };

  /* ---------- 3. Company Financial Management & Mobile Money (#/finance) ---------- */
  window.companyFinancePage = function () {
    var sub = 'pnl', canEdit = hasRole(['admin', 'manager']);
    shell('cf', '<div class="empty" style="padding-top:60px">Loading company financials...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">COMPANY FINANCE</div><h1>Accounting &amp; Liquidity.</h1><p>Company-wide P&amp;L, operating expenses, budgets, assets, liabilities and mobile money wallets.</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main');
      function draw() {
        var totalAssets = d.al.filter(function (x) { return x.item_type === 'asset' && x.status === 'active'; }).reduce(function (a, x) { return a + Number(x.value || 0); }, 0);
        var totalLiab = d.al.filter(function (x) { return x.item_type === 'liability' && x.status === 'active'; }).reduce(function (a, x) { return a + Number(x.value || 0); }, 0) + d.totalShLoans;
        var mmTotal = d.mmw.filter(function (w) { return w.is_active; }).reduce(function (a, w) { return a + Number(w.current_balance || 0); }, 0);
        var retained = d.ctx.filter(function (x) { return x.category === 'retained_earnings'; }).reduce(function (a, x) { return a + Number(x.amount || 0); }, 0) + d.netProfit;
        var body = '';
        if (sub === 'pnl') {
          body = '<div class="fbar"><strong>Consolidated Company P&amp;L &amp; Balance Summary</strong><div class="sp"></div><button class="btn o sm" id="fpdf">Print P&amp;L</button></div>' +
            table([['Line Item'], ['Amount (ZMW)', 1]], [
              ['Share Capital Contributed', zmw(d.totalCap)],
              ['Trimeldal Loans Interest &amp; Penalties (Rolled In)', zmw(d.loansRev)],
              ['Other Division Income', zmw(d.totalRev - d.loansRev)],
              ['<strong>Total Company Revenue</strong>', '<strong>' + zmw(d.totalRev) + '</strong>'],
              ['Total Operating Expenses', zmw(d.totalExp)],
              ['<strong>Net Profit / Loss</strong>', '<strong>' + zmw(d.netProfit) + '</strong>'],
              ['Retained Earnings', zmw(retained)],
              ['Total Active Assets', zmw(totalAssets)],
              ['Total Liabilities (incl. Shareholder Loans)', zmw(totalLiab)],
              ['Mobile Money Wallets Balance', zmw(mmTotal)],
              ['Cash in all accounts', zmw(d.loansCashNet)]
            ], 'No financial data.');
        } else if (sub === 'tx') {
          body = '<div class="fbar"><strong>Company Income, Expenses &amp; Commitments</strong><div class="sp"></div>' + (canEdit ? '<button class="btn p sm" id="ctxadd">+ Record Entry</button>' : '') + '</div>' +
            table([['Date'], ['Division'], ['Category'], ['Description'], ['Amount (ZMW)', 1], ['Method'], ['Status']], d.ctx.map(function (x) {
              var dv = (d.divs.filter(function (y) { return y.id === x.division_id; })[0] || {}).name || x.division_id;
              return [fd(x.tx_date), esc(dv), statusBadge(x.category), esc(x.description), zmw(x.amount), esc(x.method), statusBadge(x.status)];
            }), 'No company transactions recorded yet.');
        } else if (sub === 'budgets') {
          body = '<div class="fbar"><strong>Division Budgets vs Actuals</strong><div class="sp"></div>' + (canEdit ? '<button class="btn p sm" id="bgadd">+ Set Division Budget</button>' : '') + '</div>' +
            table([['Division'], ['Budget Income (ZMW)', 1], ['Actual Income (ZMW)', 1], ['Budget Expense (ZMW)', 1], ['Actual Expense (ZMW)', 1], ['Variance (Net)', 1]], d.divPerf.map(function (x) {
              return [esc(x.name), zmw(x.budget_income), zmw(x.income), zmw(x.budget_expense), zmw(x.expense), zmw(x.net - (x.budget_income - x.budget_expense))];
            }), 'No budgets.');
        } else if (sub === 'assets') {
          body = '<div class="fbar"><strong>Assets &amp; Liabilities Register</strong><div class="sp"></div>' + (canEdit ? '<button class="btn p sm" id="aladd">+ Add Asset / Liability</button>' : '') + '</div>' +
            table([['Type'], ['Name'], ['Division'], ['Value (ZMW)', 1], ['Acquired'], ['Status'], ['Notes']], d.al.map(function (x) {
              return [statusBadge(x.item_type), esc(x.name), esc(x.division_id), zmw(x.value), fd(x.acquired_on), statusBadge(x.status), esc(x.notes || '—')];
            }), 'No assets or liabilities recorded.');
        } else {
          body = '<div class="fbar"><strong>Mobile Money Wallets (Balance: ZMW ' + zmw(mmTotal) + ')</strong><div class="sp"></div>' + (hasRole(['admin', 'manager', 'cashier']) ? '<button class="btn p sm" id="mmadd">+ Add Wallet</button> <button class="btn o sm" id="mmrec">Reconcile</button>' : '') + '</div>' +
            table([['Provider'], ['Account Name'], ['Number / Till'], ['Current Balance (ZMW)', 1], ['Last Reconciled']], d.mmw.map(function (w) {
              return [esc(w.provider), esc(w.account_name), esc(w.account_number), zmw(w.current_balance), w.last_reconciled_at ? fd(w.last_reconciled_at.slice(0, 10)) : 'Never'];
            }), 'No mobile money wallets registered.') +
            '<div class="dsec">Recent Reconciliations</div>' +
            table([['Date'], ['Wallet ID'], ['System (ZMW)', 1], ['Actual (ZMW)', 1], ['Variance', 1], ['By']], d.mmr.slice(0, 10).map(function (r) {
              return [fd(r.rec_date), String(r.wallet_id), zmw(r.system_balance), zmw(r.actual_balance), zmw(r.variance), esc(r.reconciled_by || '—')];
            }), 'No reconciliations yet.');
        }
        m.innerHTML = '<div class="box" style="margin-top:-28px;position:relative"><div class="stabs" role="tablist">' +
          [['pnl', 'P&amp;L &amp; Balance'], ['tx', 'Income &amp; Expenses'], ['budgets', 'Budgets vs Actual'], ['assets', 'Assets &amp; Liabilities'], ['momo', 'Mobile Money Wallets']].map(function (t) {
            return '<button data-fs="' + t[0] + '" aria-current="' + (sub === t[0]) + '">' + t[1] + '</button>';
          }).join('') + '</div>' + body + '</div><dialog id="fdg"></dialog>';
        m.querySelectorAll('[data-fs]').forEach(function (b) { b.onclick = function () { sub = b.dataset.fs; draw(); }; });
        if ($('#fpdf')) $('#fpdf').onclick = function () { printHTML('Trimeldal Company P&L', '<h1>Trimeldal Ventures Limited — P&amp;L &amp; Balance Summary</h1>' + m.querySelector('.tw').innerHTML); };
        if ($('#ctxadd')) $('#ctxadd').onclick = function () { openCtxModal(d); };
        if ($('#bgadd')) $('#bgadd').onclick = function () { openBudgetModal(d); };
        if ($('#aladd')) $('#aladd').onclick = function () { openAssetModal(d); };
        if ($('#mmadd')) $('#mmadd').onclick = function () { openWalletModal(); };
        if ($('#mmrec')) $('#mmrec').onclick = function () { openRecModal(d); };
      }
      draw();
    });
  };

  function openCtxModal(d) {
    var dl = $('#fdg');
    dl.innerHTML = '<form method="dialog" id="ctxf"><h2>Record Company Transaction</h2>' +
      '<label for="ctd">Division</label><select class="in" id="ctd">' + d.divs.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join('') + '</select>' +
      '<label for="ctc">Category</label><select class="in" id="ctc"><option value="income">Income</option><option value="expense">Operating Expense</option><option value="commitment">Financial Commitment</option><option value="retained_earnings">Retained Earnings</option></select>' +
      '<label for="cta">Amount (ZMW)</label><input class="in" id="cta" type="number" min="0.01" step="0.01" required>' +
      '<label for="ctdt">Date</label><input class="in" id="ctdt" type="date" value="' + isod(new Date()) + '">' +
      '<label for="ctm">Method</label><select class="in" id="ctm"><option>Bank Transfer</option><option>Cash</option><option>Mobile Money</option></select>' +
      '<label for="ctds">Description</label><input class="in" id="ctds" required>' +
      '<div id="cte" style="color:#B3261E;font-size:14px;min-height:20px;margin-bottom:8px"></div>' +
      '<div class="dacts"><button class="btn o" type="button" id="ctx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
    $('#ctx').onclick = function () { dl.close(); };
    $('#ctxf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      api('company_transactions', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ division_id: $('#ctd').value, category: $('#ctc').value, amount: +$('#cta').value, tx_date: $('#ctdt').value, method: $('#ctm').value, description: $('#ctds').value.trim(), recorded_by: USER }) })
        .then(function () { dl.close(); companyFinancePage(); }).catch(function (e) { $('#cte').textContent = e.message; });
    });
    dl.showModal();
  }
  function openBudgetModal(d) {
    var dl = $('#fdg');
    dl.innerHTML = '<form method="dialog" id="bgf"><h2>Set Division Budget</h2>' +
      '<label for="bgd">Division</label><select class="in" id="bgd">' + d.divs.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join('') + '</select>' +
      '<label for="bgp">Period (YYYY-MM)</label><input class="in" id="bgp" type="month" required value="' + isod(new Date()).slice(0, 7) + '">' +
      '<label for="bgi">Budgeted Income (ZMW)</label><input class="in" id="bgi" type="number" min="0" step="0.01" value="0">' +
      '<label for="bge">Budgeted Expense (ZMW)</label><input class="in" id="bge" type="number" min="0" step="0.01" value="0">' +
      '<div class="dacts"><button class="btn o" type="button" id="bgx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
    $('#bgx').onclick = function () { dl.close(); };
    $('#bgf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      api('division_budgets', '?on_conflict=division_id,period', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'resolution=merge-duplicates,return=minimal' }, body: JSON.stringify({ division_id: $('#bgd').value, period: $('#bgp').value, budget_income: +$('#bgi').value || 0, budget_expense: +$('#bge').value || 0 }) })
        .then(function () { dl.close(); companyFinancePage(); }).catch(function (e) { alert(e.message); });
    });
    dl.showModal();
  }
  function openAssetModal(d) {
    var dl = $('#fdg');
    dl.innerHTML = '<form method="dialog" id="alf"><h2>Add Asset or Liability</h2>' +
      '<label for="alt">Type</label><select class="in" id="alt"><option value="asset">Asset</option><option value="liability">Liability</option></select>' +
      '<label for="aln">Name</label><input class="in" id="aln" required>' +
      '<label for="ald">Division</label><select class="in" id="ald">' + d.divs.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join('') + '</select>' +
      '<label for="alv">Value (ZMW)</label><input class="in" id="alv" type="number" min="0" step="0.01" required>' +
      '<label for="aldt">Date</label><input class="in" id="aldt" type="date" value="' + isod(new Date()) + '">' +
      '<div class="dacts"><button class="btn o" type="button" id="alx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
    $('#alx').onclick = function () { dl.close(); };
    $('#alf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      api('assets_liabilities', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ item_type: $('#alt').value, name: $('#aln').value.trim(), division_id: $('#ald').value, value: +$('#alv').value, acquired_on: $('#aldt').value }) })
        .then(function () { dl.close(); companyFinancePage(); }).catch(function (e) { alert(e.message); });
    });
    dl.showModal();
  }
  function openWalletModal() {
    var dl = $('#fdg');
    dl.innerHTML = '<form method="dialog" id="mmf"><h2>Add Mobile Money Wallet</h2>' +
      '<label for="mmp">Provider</label><select class="in" id="mmp"><option>Airtel Money</option><option>MTN MoMo</option><option>Zamtel Kwacha</option></select>' +
      '<label for="mma">Account Name</label><input class="in" id="mma" required placeholder="Trimeldal Merchant">' +
      '<label for="mmn">Phone / Till Number</label><input class="in" id="mmn" required>' +
      '<label for="mmb">Opening Balance (ZMW)</label><input class="in" id="mmb" type="number" step="0.01" value="0">' +
      '<div class="dacts"><button class="btn o" type="button" id="mmx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
    $('#mmx').onclick = function () { dl.close(); };
    $('#mmf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var bal = +$('#mmb').value || 0;
      api('mobile_money_wallets', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ provider: $('#mmp').value, account_name: $('#mma').value.trim(), account_number: $('#mmn').value.trim(), opening_balance: bal, current_balance: bal }) })
        .then(function () { dl.close(); companyFinancePage(); }).catch(function (e) { alert(e.message); });
    });
    dl.showModal();
  }
  function openRecModal(d) {
    if (!d.mmw.length) { alert('Add a wallet first.'); return; }
    var dl = $('#fdg');
    dl.innerHTML = '<form method="dialog" id="mrf"><h2>Reconcile Mobile Money Wallet</h2>' +
      '<label for="mrw">Wallet</label><select class="in" id="mrw">' + d.mmw.map(function (w) { return '<option value="' + w.id + '">' + esc(w.provider + ' - ' + w.account_number) + ' (Sys: ZMW ' + zmw(w.current_balance) + ')</option>'; }).join('') + '</select>' +
      '<label for="mra">Actual Wallet Balance (ZMW)</label><input class="in" id="mra" type="number" step="0.01" required>' +
      '<label for="mrn">Notes</label><input class="in" id="mrn" placeholder="Daily float check">' +
      '<div class="dacts"><button class="btn o" type="button" id="mrx">Cancel</button><button class="btn p" type="submit">Reconcile</button></div></form>';
    $('#mrx').onclick = function () { dl.close(); };
    $('#mrf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var wid = parseInt($('#mrw').value, 10), w = d.mmw.filter(function (x) { return x.id === wid; })[0], act = +$('#mra').value;
      Promise.all([
        api('mobile_money_reconciliations', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ wallet_id: wid, system_balance: w.current_balance, actual_balance: act, notes: $('#mrn').value.trim() || null, reconciled_by: USER }) }),
        api('mobile_money_wallets', '?id=eq.' + wid, { method: 'PATCH', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ current_balance: act, last_reconciled_at: new Date().toISOString() }) })
      ]).then(function () { dl.close(); companyFinancePage(); }).catch(function (e) { alert(e.message); });
    });
    dl.showModal();
  }

  /* ---------- 4. Project & Task Tracking (#/projects) ---------- */
  window.projectsPage = function () {
    var canEdit = hasRole(['admin', 'manager', 'loan_officer']);
    var canManage = hasRole(['admin', 'manager']);
    shell('prj', '<div class="empty" style="padding-top:60px">Loading projects...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">OPERATIONS</div><h1>Projects &amp; Tasks.</h1><p>Track budgets, actual expenditure, deadlines, completion percentages and tasks across all divisions.</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main');
      var rows = d.prj.map(function (p) {
        var delayed = p.status !== 'completed' && !!p.due_date && p.due_date < d.today;
        return [esc(p.id), esc(p.name), esc(p.division_id), esc(p.owner_name), zmw(p.budget), zmw(p.actual_spend), fd(p.due_date), p.completion_pct + '%', statusBadge(delayed ? 'delayed' : p.status), '<a class="btn o sm" href="#/project/' + encodeURIComponent(p.id) + '">Open</a> <button class="btn o sm" data-pm="' + esc(p.id) + '">Tasks</button>'];
      });
      m.innerHTML = '<div class="box" style="margin-top:-28px;position:relative">' +
        (d.delayedPrj.length ? '<div class="err" style="margin:0 0 16px">' + d.delayedPrj.length + ' delayed project(s) past deadline: ' + d.delayedPrj.map(function (p) { return esc(p.name); }).join(', ') + '</div>' : '') +
        (function () {
          var b = budgetAlerts(d.prj);
          if (!b.over.length && !b.warn.length) return '';
          return '<div class="err" style="margin:0 0 16px">' +
            (b.over.length ? b.over.length + ' project(s) over budget (100%+): ' + b.over.map(function (p) { return esc(p.name); }).join(', ') + '. ' : '') +
            (b.warn.length ? b.warn.length + ' project(s) at 80%+ of budget: ' + b.warn.map(function (p) { return esc(p.name); }).join(', ') : '') + '</div>';
        })() +
        '<div class="fbar"><strong>' + d.prj.length + ' project(s)</strong><div class="sp"></div>' + (canManage ? '<button class="btn o sm" id="ptpl">+ New from Template</button> ' : '') + (canEdit ? '<button class="btn p sm" id="padd">+ New Project</button>' : '') + '</div>' +
        table([['ID'], ['Project'], ['Division'], ['Owner'], ['Budget', 1], ['Actual', 1], ['Due Date'], ['Done %', 1], ['Status'], ['Actions']], rows, 'No projects registered yet.') +
        '</div><dialog id="pdg"></dialog><dialog id="ptd" style="width:min(680px,95vw)"></dialog>';

      if ($('#ptpl')) $('#ptpl').onclick = function () { newProjectFromTemplate(); };
      if ($('#padd')) $('#padd').onclick = function () {
        var dl = $('#pdg');
        dl.innerHTML = '<form method="dialog" id="pf2"><h2>New Project</h2>' +
          '<label for="pn">Project Name</label><input class="in" id="pn" required>' +
          '<label for="pdv">Division</label><select class="in" id="pdv">' + d.divs.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join('') + '</select>' +
          '<label for="po">Responsible Person</label><input class="in" id="po" required value="' + esc(USER) + '">' +
          '<label for="pb">Approved Budget (ZMW)</label><input class="in" id="pb" type="number" min="0" step="0.01" value="0">' +
          '<label for="pdd">Due Date</label><input class="in" id="pdd" type="date" required value="' + isod(new Date(Date.now() + 30 * 86400000)) + '">' +
          '<label for="pds">Description</label><input class="in" id="pds">' +
          '<label for="pdc">Supporting Document (optional)</label><input class="in" id="pdc" type="file" style="padding:10px">' +
          '<div class="dacts"><button class="btn o" type="button" id="px">Cancel</button><button class="btn p" type="submit">Create</button></div></form>';
        $('#px').onclick = function () { dl.close(); };
        $('#pf2').addEventListener('submit', function (ev) {
          ev.preventDefault();
          var fl = $('#pdc').files[0];
          (fl ? uploadDoc('projects', fl) : Promise.resolve(null)).then(function (docPath) {
            return api('projects', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ name: $('#pn').value.trim(), division_id: $('#pdv').value, owner_name: $('#po').value.trim(), budget: +$('#pb').value || 0, due_date: $('#pdd').value, description: $('#pds').value.trim() || null, status: 'in_progress', doc_path: docPath }) });
          }).then(function () { dl.close(); projectsPage(); }).catch(function (e) { alert(e.message); });
        });
        dl.showModal();
      };

      m.querySelectorAll('[data-pm]').forEach(function (b) {
        b.onclick = function () {
          var p = d.prj.filter(function (x) { return x.id === b.dataset.pm; })[0];
          if (!p) return;
          var tasks = d.tsk.filter(function (t) { return t.project_id === p.id; }), dl = $('#ptd');
          dl.innerHTML = '<button class="dclose" id="ptx">×</button><h2>' + esc(p.name) + '</h2><p class="mut">' + esc(p.id) + ' · Owner: ' + esc(p.owner_name) + ' · Budget: ZMW ' + zmw(p.budget) + ' / Actual: ZMW ' + zmw(p.actual_spend) + '</p>' +
            (p.doc_path ? '<p><button class="btn o sm" id="pdoc">View Supporting Doc</button></p>' : '') +
            table([['Task'], ['Assignee'], ['Due'], ['%'], ['Status']], tasks.map(function (t) { return [esc(t.title), esc(t.assignee), fd(t.due_date), t.completion_pct + '%', statusBadge(t.status)]; }), 'No tasks yet.') +
            (canEdit ? '<form id="tkf" class="fbar" style="margin-top:12px"><input class="in" id="tkt" placeholder="New task..." required style="flex:1"><input class="in" id="tka" placeholder="Assignee" value="' + esc(USER) + '"><input class="in" id="tkd" type="date" value="' + esc(p.due_date) + '"><button class="btn p sm" type="submit">Add Task</button></form>' +
              '<div class="fbar" style="margin-top:10px"><label style="margin:0">Update %:</label><input id="pup" type="number" min="0" max="100" class="in" style="width:90px" value="' + p.completion_pct + '"><button class="btn o sm" id="psv">Save Progress</button></div>' : '');
          $('#ptx').onclick = function () { dl.close(); };
          if ($('#pdoc')) $('#pdoc').onclick = function () { signedUrl(p.doc_path).then(function (u) { window.open(u, '_blank'); }); };
          if ($('#tkf')) $('#tkf').addEventListener('submit', function (ev) {
            ev.preventDefault();
            api('project_tasks', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ project_id: p.id, title: $('#tkt').value.trim(), assignee: $('#tka').value.trim(), due_date: $('#tkd').value }) })
              .then(function () { dl.close(); projectsPage(); }).catch(function (e) { alert(e.message); });
          });
          if ($('#psv')) $('#psv').onclick = function () {
            // Spend is not editable here: actual_spend is derived from paid expenses (migration 009).
            var pct = parseInt($('#pup').value, 10) || 0;
            api('projects', '?id=eq.' + encodeURIComponent(p.id), { method: 'PATCH', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ completion_pct: pct }) })
              .then(function () { dl.close(); projectsPage(); }).catch(function (e) { alert(e.message); });
          };
          dl.showModal();
        };
      });
    });
  };

  /* ---------- 4b. Management Requests & Approvals (#/requests) ---------- */
  window.requestsPage = function () {
    var role = (getSession() || {}).role;
    var canCreate = hasRole(['admin', 'manager', 'loan_officer', 'cashier']);
    var canLead = hasRole(['admin', 'manager']);
    shell('req', '<div class="empty" style="padding-top:60px">Loading requests...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">MANAGEMENT</div><h1>Requests &amp; Approvals.</h1><p>Submit requests for management approval. The approver depends on the amount, and approved requests become tracked projects.</p></section>');
    Promise.all([
      safeApi('management_requests', '?select=*&order=created_at.desc'),
      safeApi('divisions', '?select=id,name&order=name.asc'),
      safeApi('projects', '?select=id,request_id'),
      safeApi('request_approval_rules', '?select=*&is_active=eq.true')
    ]).then(function (r) {
      var reqs = r[0] || [], divs = r[1] || [], prjs = r[2] || [], rules = r[3] || [];
      var divName = function (id) { var x = divs.filter(function (dv) { return dv.id === id; })[0]; return x ? x.name : '—'; };
      var projFor = function (id) { return prjs.filter(function (p) { return p.request_id === id; })[0]; };
      var canDecide = function (q) { return role === 'admin' || (role === 'manager' && q.required_role === 'manager'); };

      var rows = reqs.map(function (q) {
        var p = projFor(q.id), act = '';
        if (q.status === 'submitted' && canDecide(q)) act += '<button class="btn p sm" data-rd="' + esc(q.id) + '">Decide</button> ';
        if (q.status === 'returned' && q.requested_by === USER) act += '<button class="btn p sm" data-rs="' + esc(q.id) + '">Resubmit</button> ';
        if (q.status === 'returned' && q.decision_comment) act += '<span class="mut">' + esc(q.decision_comment) + '</span>';
        if (q.status === 'approved' && !p && canLead) act += '<button class="btn o sm" data-rp="' + esc(q.id) + '">Create Project</button> ';
        if (p) act += '<span class="mut">Project ' + esc(p.id) + '</span>';
        var urgent = q.priority === 'urgent' || q.priority === 'high' ? ' <span class="mut">[' + esc(q.priority) + ']</span>' : '';
        return [esc(q.id), esc(q.title) + urgent, esc(q.request_type), esc(divName(q.division_id)), zmw(q.amount), esc(q.required_role), statusBadge(q.status), esc(q.requested_by || '—'), act || '—'];
      });

      var m = $('#main');
      m.innerHTML = '<div class="box" style="margin-top:-28px;position:relative">' +
        '<div class="fbar"><strong>' + reqs.length + ' request(s)</strong><div class="sp"></div>' + (canCreate ? '<button class="btn p sm" id="rnew">+ New Request</button>' : '') + '</div>' +
        table([['ID'], ['Title'], ['Type'], ['Division'], ['Amount', 1], ['Approver'], ['Status'], ['Requested by'], ['Actions']], rows, 'No management requests yet.') +
        '</div><dialog id="rqd" style="width:min(640px,95vw)"></dialog>';

      // Mirrors the server-side rule choice (most specific, then highest threshold). The database decides on submit.
      function approverFor(type, div, amt) {
        var match = rules.filter(function (x) {
          return (!x.request_type || x.request_type === type) && (!x.division_id || x.division_id === div) &&
            amt >= Number(x.min_amount) && (x.max_amount == null || amt <= Number(x.max_amount));
        });
        match.sort(function (a, b) {
          var sa = (a.request_type ? 1 : 0) + (a.division_id ? 1 : 0), sb = (b.request_type ? 1 : 0) + (b.division_id ? 1 : 0);
          return sb - sa || Number(b.min_amount) - Number(a.min_amount);
        });
        return match.length ? match[0].approver_role : 'admin';
      }

      if ($('#rnew')) $('#rnew').onclick = function () {
        var dl = $('#rqd');
        dl.innerHTML = '<form method="dialog" id="rqf"><h2>New Management Request</h2>' +
          '<label for="rqt">Title</label><input class="in" id="rqt" required maxlength="140">' +
          '<div class="fbar" style="flex-wrap:wrap;gap:10px"><div style="flex:1;min-width:180px"><label for="rqy">Request type</label><select class="in" id="rqy"><option value="project">Project</option><option value="purchase">Purchase</option><option value="expenditure">Expenditure</option><option value="investment">Investment</option><option value="other">Other (no amount needed)</option></select></div>' +
          '<div style="flex:1;min-width:180px"><label for="rqk">Category</label><select class="in" id="rqk"><option value="">— Select —</option><option value="equipment">Equipment</option><option value="property">Property</option><option value="software">Software</option><option value="staffing">Staffing</option><option value="marketing">Marketing</option><option value="legal">Legal and compliance</option><option value="operations">Operations</option><option value="capital">Capital</option><option value="other">Other</option></select></div></div>' +
          '<div class="fbar" style="flex-wrap:wrap;gap:10px"><div style="flex:1;min-width:180px"><label for="rqv">Division</label><select class="in" id="rqv"><option value="">— None —</option>' + divs.map(function (dv) { return '<option value="' + esc(dv.id) + '">' + esc(dv.name) + '</option>'; }).join('') + '</select></div>' +
          '<div style="flex:1;min-width:180px"><label for="rqa">Amount (ZMW)</label><input class="in" id="rqa" type="number" min="0" step="0.01" value="0" required></div></div>' +
          '<div class="fbar" style="flex-wrap:wrap;gap:10px"><div style="flex:1;min-width:180px"><label for="rqpr">Priority</label><select class="in" id="rqpr"><option value="normal">Normal</option><option value="low">Low</option><option value="high">High</option><option value="urgent">Urgent</option></select></div>' +
          '<div style="flex:1;min-width:180px"><label for="rqn">Needed by</label><input class="in" id="rqn" type="date"></div></div>' +
          '<p class="mut" id="rqp" style="margin:8px 0" role="status"></p>' +
          '<label for="rqde">Description</label><textarea class="in" id="rqde" rows="2"></textarea>' +
          '<label for="rqj">Justification <span class="mut" id="rqjn"></span></label><textarea class="in" id="rqj" rows="3" placeholder="Why is this needed, and what happens if it is not approved?"></textarea>' +
          '<label for="rqf2">Attachments (quotes, invoices, plans; up to 5 files, PDF or images)</label><input class="in" id="rqf2" type="file" multiple accept="image/*,application/pdf">' +
          '<p class="err" id="rqerr" role="alert"></p>' +
          '<div class="dacts"><button class="btn o" type="button" id="rqx">Cancel</button><button class="btn p" type="submit" id="rqsub">Submit</button></div></form>';
        var preview = function () {
          var spend = $('#rqy').value !== 'other';
          $('#rqp').textContent = 'Approver required: ' + approverFor($('#rqy').value, $('#rqv').value, +$('#rqa').value || 0);
          $('#rqjn').textContent = spend ? '(required, at least 20 characters)' : '(optional)';
          $('#rqa').min = spend ? '0.01' : '0';
        };
        ['rqy', 'rqv', 'rqa'].forEach(function (id) { $('#' + id).onchange = preview; $('#' + id).oninput = preview; });
        preview();
        $('#rqx').onclick = function () { dl.close(); };
        $('#rqf').addEventListener('submit', function (ev) {
          ev.preventDefault();
          var err = function (msg) { $('#rqerr').textContent = msg; $('#rqsub').disabled = false; };
          var type = $('#rqy').value, just = $('#rqj').value.trim(), files = Array.prototype.slice.call($('#rqf2').files || []);
          $('#rqerr').textContent = '';
          if (type !== 'other' && !(+$('#rqa').value > 0)) return err('Enter an amount above zero.');
          if (type !== 'other' && just.length < 20) return err('Write a justification of at least 20 characters.');
          if (files.length > 5) return err('Attach at most 5 files.');
          if (files.some(function (f) { return f.size > 10 * 1024 * 1024; })) return err('Each file must be 10 MB or smaller.');
          $('#rqsub').disabled = true;
          Promise.all(files.map(function (f) {
            return uploadDoc('requests/' + new Date().getFullYear(), f).then(function (p) { return { name: f.name, path: p }; });
          })).then(function (atts) {
            return api('management_requests', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({
              title: $('#rqt').value.trim(), request_type: type, category: $('#rqk').value || null, division_id: $('#rqv').value || null,
              amount: +$('#rqa').value || 0, priority: $('#rqpr').value, needed_by: $('#rqn').value || null,
              description: $('#rqde').value.trim() || null, justification: just || null, attachments: atts, requested_by: USER, status: 'submitted' }) });
          }).then(function () { dl.close(); requestsPage(); }).catch(function (e) { err(e.message); });
        });
        dl.showModal();
      };

      m.querySelectorAll('[data-rd]').forEach(function (b) {
        b.onclick = function () {
          var q = reqs.filter(function (x) { return x.id === b.dataset.rd; })[0];
          if (!q) return;
          var dl = $('#rqd');
          dl.innerHTML = '<button class="dclose" id="rqcl">×</button><h2>' + esc(q.id) + ' · ' + esc(q.title) + '</h2>' +
            '<p class="mut">Amount: ZMW ' + zmw(q.amount) + ' · Requested by ' + esc(q.requested_by || '—') + '</p>' +
            '<p class="mut">' + [q.category ? 'Category: ' + esc(q.category) : '', 'Priority: ' + esc(q.priority || 'normal'), q.needed_by ? 'Needed by ' + esc(q.needed_by) : ''].filter(Boolean).join(' · ') + '</p>' +
            (q.description ? '<p>' + esc(q.description) + '</p>' : '') +
            (q.justification ? '<p><strong>Justification:</strong> ' + esc(q.justification) + '</p>' : '') +
            ((q.attachments || []).length ? '<p>' + q.attachments.map(function (a, i) { return '<button class="btn o sm rqatt" data-i="' + i + '">' + esc(a.name) + '</button>'; }).join(' ') + '</p>' : '') +
            '<label for="rqc">Decision comment (required to reject or return)</label><input class="in" id="rqc">' +
            '<div class="dacts"><button class="btn o" id="rqrej">Reject</button><button class="btn o" id="rqret">Return for rework</button><button class="btn p" id="rqok">Approve</button></div>';
          $('#rqcl').onclick = function () { dl.close(); };
          dl.querySelectorAll('.rqatt').forEach(function (ab) {
            ab.onclick = function () { signedUrl(q.attachments[+ab.dataset.i].path).then(function (u) { window.open(u, '_blank'); }).catch(function (e) { alert(e.message); }); };
          });
          var decide = function (dec) {
            if (dec !== 'approved' && !$('#rqc').value.trim()) return alert('Enter a comment first.');
            rpc('decide_management_request', { p_id: q.id, p_decision: dec, p_comment: $('#rqc').value || null })
              .then(function () { dl.close(); requestsPage(); }).catch(function (e) { alert(e.message); });
          };
          $('#rqok').onclick = function () { decide('approved'); };
          $('#rqrej').onclick = function () { decide('rejected'); };
          $('#rqret').onclick = function () { decide('returned'); };
          dl.showModal();
        };
      });

      m.querySelectorAll('[data-rs]').forEach(function (b) {
        b.onclick = function () {
          var q = reqs.filter(function (x) { return x.id === b.dataset.rs; })[0];
          if (!q) return;
          var amt = prompt('Amount (ZMW) for the resubmitted request:', q.amount);
          if (amt === null) return;
          var desc = prompt('Updated description (leave empty to keep the current one):', q.description || '');
          if (desc === null) return;
          rpc('resubmit_management_request', { p_id: q.id, p_description: desc || null, p_amount: +amt })
            .then(function () { requestsPage(); }).catch(function (e) { alert(e.message); });
        };
      });

      m.querySelectorAll('[data-rp]').forEach(function (b) {
        b.onclick = function () {
          var q = reqs.filter(function (x) { return x.id === b.dataset.rp; })[0];
          if (!q) return;
          var dl = $('#rqd');
          dl.innerHTML = '<button class="dclose" id="rpcl">×</button><h2>Create project from ' + esc(q.id) + '</h2>' +
            '<p class="mut">The project budget will be set to the approved amount (ZMW ' + zmw(q.amount) + ').</p>' +
            '<label for="rpm">Responsible person</label><input class="in" id="rpm" required value="' + esc(USER) + '">' +
            '<label for="rpdd">Due date</label><input class="in" id="rpdd" type="date" required value="' + isod(new Date(Date.now() + 30 * 86400000)) + '">' +
            '<div class="dacts"><button class="btn p" id="rpgo">Create Project</button></div>';
          $('#rpcl').onclick = function () { dl.close(); };
          $('#rpgo').onclick = function () {
            rpc('create_project_from_request', { p_request_id: q.id, p_manager: $('#rpm').value.trim(), p_due_date: $('#rpdd').value })
              .then(function () { dl.close(); requestsPage(); }).catch(function (e) { alert(e.message); });
          };
          dl.showModal();
        };
      });
    });
  };

  /* ---------- 5. Company-Wide Reports & Analytics (#/reports) ---------- */
  window.companyReportsPage = function () {
    var sub = 'monthly';
    shell('rep', '<div class="empty" style="padding-top:60px">Loading company reports...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">ANALYTICS</div><h1>Company Reports.</h1><p>Monthly, quarterly, annual, departmental, shareholder, project, budget and asset reports with Excel &amp; PDF export.</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main');
      function draw() {
        var cols = [], rows = [], title = '';
        if (sub === 'monthly' || sub === 'quarterly' || sub === 'annual') {
          var byP = {};
          var keyFn = function (dt) {
            var s = String(dt || d.today);
            if (sub === 'annual') return s.slice(0, 4);
            if (sub === 'quarterly') return s.slice(0, 4) + '-Q' + (Math.floor((parseInt(s.slice(5, 7), 10) - 1) / 3) + 1);
            return s.slice(0, 7);
          };
          d.ctx.filter(function (x) { return x.status !== 'cancelled'; }).forEach(function (x) {
            var k = keyFn(x.tx_date); if (!byP[k]) byP[k] = { inc: 0, exp: 0 };
            if (x.category === 'income') byP[k].inc += Number(x.amount);
            if (x.category === 'expense') byP[k].exp += Number(x.amount);
          });
          d.loans.filter(function (l) { return l.status !== 'rejected' && l.status !== 'draft'; }).forEach(function (l) {
            var k = keyFn(l.loan_date); if (!byP[k]) byP[k] = { inc: 0, exp: 0 };
            byP[k].inc += Number(l.principal || 0) * (Number(l.rate || 10) / 100 * Number(l.weeks || 1)) + Number(l.penalty_accrued || 0);
          });
          title = (sub === 'monthly' ? 'Monthly Management' : sub === 'quarterly' ? 'Quarterly Performance' : 'Annual Company') + ' Report';
          cols = [['Period'], ['Total Income (ZMW)', 1], ['Operating Expenses (ZMW)', 1], ['Net Profit (ZMW)', 1]];
          rows = Object.keys(byP).sort().reverse().map(function (k) { return [k, zmw(byP[k].inc), zmw(byP[k].exp), zmw(byP[k].inc - byP[k].exp)]; });
        } else if (sub === 'dept') {
          title = 'Departmental Financial Report';
          cols = [['Division'], ['Manager'], ['Income (ZMW)', 1], ['Expenses (ZMW)', 1], ['Net Profit (ZMW)', 1]];
          rows = d.divPerf.map(function (x) { return [esc(x.name), esc(x.manager_name || '—'), zmw(x.income), zmw(x.expense), zmw(x.net)]; });
        } else if (sub === 'sh') {
          title = 'Shareholder Contribution Statements';
          cols = [['Shareholder'], ['Ownership %', 1], ['Capital (ZMW)', 1], ['Funding %', 1], ['Sh. Loans', 1], ['Dividends', 1]];
          rows = d.sh.map(function (s) { return [esc(s.full_name), s.ownership_pct + '%', zmw(s.cap), s.funding_pct + '%', zmw(s.loan_bal), zmw(s.dividends)]; });
        } else if (sub === 'prj') {
          title = 'Project Progress Report';
          cols = [['ID'], ['Project'], ['Division'], ['Budget', 1], ['Actual', 1], ['Due'], ['Done %', 1], ['Status']];
          rows = d.prj.map(function (p) { return [esc(p.id), esc(p.name), esc(p.division_id), zmw(p.budget), zmw(p.actual_spend), fd(p.due_date), p.completion_pct + '%', esc(p.status)]; });
        } else if (sub === 'bva') {
          title = 'Budget vs Actual Report';
          cols = [['Division'], ['Budget Inc.', 1], ['Actual Inc.', 1], ['Budget Exp.', 1], ['Actual Exp.', 1], ['Net Variance', 1]];
          rows = d.divPerf.map(function (x) { return [esc(x.name), zmw(x.budget_income), zmw(x.income), zmw(x.budget_expense), zmw(x.expense), zmw(x.net - (x.budget_income - x.budget_expense))]; });
        } else {
          title = 'Asset & Liability Report';
          cols = [['Type'], ['Item'], ['Division'], ['Value (ZMW)', 1], ['Acquired'], ['Status']];
          rows = d.al.map(function (x) { return [esc(x.item_type), esc(x.name), esc(x.division_id), zmw(x.value), fd(x.acquired_on), esc(x.status)]; });
        }
        m.innerHTML = '<div class="box" style="margin-top:-28px;position:relative"><div class="stabs" role="tablist">' +
          [['monthly', 'Monthly'], ['quarterly', 'Quarterly'], ['annual', 'Annual'], ['dept', 'Divisions'], ['sh', 'Shareholders'], ['prj', 'Projects'], ['bva', 'Budget vs Actual'], ['assets', 'Assets']].map(function (t) {
            return '<button data-cr="' + t[0] + '" aria-current="' + (sub === t[0]) + '">' + t[1] + '</button>';
          }).join('') + '</div><div class="fbar"><strong>' + esc(title) + '</strong><div class="sp"></div><button class="btn o sm" id="crcsv">Export CSV</button><button class="btn o sm" id="crxls">Export Excel</button><button class="btn o sm" id="crpdf">Print / PDF</button></div>' +
          table(cols, rows, 'No records for this report.') + '</div>';
        m.querySelectorAll('[data-cr]').forEach(function (b) { b.onclick = function () { sub = b.dataset.cr; draw(); }; });
        $('#crcsv').onclick = function () { exportCSV('trimeldal-' + sub, cols, rows); };
        $('#crxls').onclick = function () { exportExcel('trimeldal-' + sub, cols, rows); };
        $('#crpdf').onclick = function () { printHTML(title, '<h1>' + esc(title) + '</h1>' + table(cols, rows, 'No records.')); };
      }
      draw();
    });
  };

  /* ---------- 6. Reusable Business Division Workspace (#/w/:id) ---------- */
  window.divisionWorkspace = function (id) {
    var b = BIZ.filter(function (x) { return x.id === id; })[0];
    if (!b) { location.hash = '#/workplaces'; return; }
    var canEdit = hasRole(['admin', 'manager']);
    shell('w', '<div class="empty" style="padding-top:60px">Loading ' + esc(b.name) + '...</div>',
      '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">DIVISION WORKSPACE</div><h1>' + esc(b.name) + '.</h1><p>' + esc(b.desc) + '</p></section>');
    fetchEnterpriseData().then(function (d) {
      var m = $('#main'), dv = d.divPerf.filter(function (x) { return x.id === id; })[0] || { name: b.name, manager_name: 'Castrol Chilambe', income: 0, expense: 0, net: 0, budget_income: 0, budget_expense: 0 };
      var txs = d.ctx.filter(function (x) { return x.division_id === id; });
      var prjs = d.prj.filter(function (p) { return p.division_id === id; });
      m.innerHTML = '<div class="kpis">' +
        '<div class="kpi"><div class="l">Budgeted Income</div><div class="v">' + zmw(dv.budget_income) + '</div></div>' +
        '<div class="kpi"><div class="l">Actual Income</div><div class="v">' + zmw(dv.income) + '</div></div>' +
        '<div class="kpi"><div class="l">Expenses</div><div class="v">' + zmw(dv.expense) + '</div></div>' +
        '<div class="kpi' + (dv.net < 0 ? ' warn' : '') + '"><div class="l">Net Profit / Loss</div><div class="v">' + zmw(dv.net) + '</div></div></div>' +
        '<div class="box" style="margin-bottom:20px"><div class="fbar"><strong>Manager: ' + esc(dv.manager_name || 'Unassigned') + '</strong><div class="sp"></div>' +
        (canEdit ? '<button class="btn p sm" id="dvadd">+ Record Income / Expense</button>' : '') + ' <a class="btn o sm" href="#/projects" style="text-decoration:none">Projects (' + prjs.length + ')</a> <a class="btn o sm" href="#/company" style="text-decoration:none">Company Dashboard</a></div>' +
        table([['Date'], ['Category'], ['Description'], ['Amount (ZMW)', 1], ['Method'], ['Status']], txs.map(function (x) {
          return [fd(x.tx_date), statusBadge(x.category), esc(x.description), zmw(x.amount), esc(x.method), statusBadge(x.status)];
        }), 'No income or expense entries for this division yet.') + '</div><dialog id="dvd"></dialog>';
      if ($('#dvadd')) $('#dvadd').onclick = function () {
        var dl = $('#dvd');
        dl.innerHTML = '<form method="dialog" id="dvf"><h2>' + esc(b.name) + ' — New Entry</h2>' +
          '<label for="dvc">Category</label><select class="in" id="dvc"><option value="income">Income</option><option value="expense">Expense</option></select>' +
          '<label for="dva">Amount (ZMW)</label><input class="in" id="dva" type="number" min="0.01" step="0.01" required>' +
          '<label for="dvdt">Date</label><input class="in" id="dvdt" type="date" value="' + isod(new Date()) + '">' +
          '<label for="dvds">Description</label><input class="in" id="dvds" required>' +
          '<div class="dacts"><button class="btn o" type="button" id="dvx">Cancel</button><button class="btn p" type="submit">Save</button></div></form>';
        $('#dvx').onclick = function () { dl.close(); };
        $('#dvf').addEventListener('submit', function (ev) {
          ev.preventDefault();
          api('company_transactions', '', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify({ division_id: id, category: $('#dvc').value, amount: +$('#dva').value, tx_date: $('#dvdt').value, description: $('#dvds').value.trim(), recorded_by: USER }) })
            .then(function () { dl.close(); divisionWorkspace(id); }).catch(function (e) { alert(e.message); });
        });
        dl.showModal();
      };
    });
  };
})();
