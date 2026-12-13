/* Trimeldal Ventures Limited — Project Management (#/project/<id>): milestones, tasks, documents, expenditure approval, closure verification and template-based projects */
(function () {
  var STAFF = ['admin', 'manager', 'loan_officer', 'cashier'];
  var TASK_STATUS = [['pending', 'Pending'], ['in_progress', 'In progress'], ['completed', 'Completed'], ['blocked', 'Blocked']];
  var PRIORITY = [['high', 'High'], ['medium', 'Medium'], ['low', 'Low']];
  var CHECKLIST = [
    ['certificate', 'Certificate of Incorporation attached'],
    ['constitution', 'Approved company constitution attached'],
    ['shareholders', 'Confirmed shareholder records attached'],
    ['tax', 'Applicable tax registration evidence attached'],
    ['licences', 'Relevant licences and compliance documents attached'],
    ['expenditure', 'Final expenditure report prepared']
  ];
  var GOOD = ['completed', 'uploaded', 'paid', 'approved'];
  var BAD = ['delayed', 'blocked', 'rejected', 'required'];

  function enc(v) { return encodeURIComponent(v); }
  function fail(e) { alert(e.message); }
  function today() { return isod(new Date()); }
  function json(method, body) { return { method: method, headers: { 'Content-Type': 'application/json', 'Prefer': 'return=minimal' }, body: JSON.stringify(body) }; }
  function slug(s) { return String(s).replace(/[^a-z0-9]+/gi, '-').replace(/^-+|-+$/g, '').toLowerCase(); }
  function sumOf(list) { return list.reduce(function (a, x) { return a + Number(x.amount || 0); }, 0); }
  function opts(list, cur) {
    return list.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (String(o[0]) === String(cur) ? ' selected' : '') + '>' + esc(o[1]) + '</option>'; }).join('');
  }
  function pill(st) {
    var cls = GOOD.indexOf(st) > -1 ? 'c' : BAD.indexOf(st) > -1 ? 'o' : '';
    return '<span class="pillst ' + cls + '">' + esc(String(st || '').replace(/_/g, ' ')) + '</span>';
  }
  function dialog(id) {
    var el = document.getElementById(id);
    if (!el) {
      el = document.createElement('dialog');
      el.id = id;
      el.style.width = 'min(680px,95vw)';
      document.body.appendChild(el);
    }
    return el;
  }
  function isLate(t) { return t.status !== 'completed' && !!t.due_date && t.due_date < today(); }

  function load(id) {
    var pid = '?project_id=eq.' + enc(id);
    return Promise.all([
      api('projects', '?id=eq.' + enc(id) + '&select=*'),
      api('project_stages', pid + '&select=*&order=stage_no.asc'),
      api('project_tasks', pid + '&select=*&order=sort_order.asc,id.asc'),
      api('project_documents', pid + '&select=*&order=id.asc'),
      api('project_expenses', pid + '&select=*&order=created_at.desc'),
      api('project_closure_requests', pid + '&select=*&order=submitted_at.desc'),
      safeApi('project_notifications', pid + '&select=*&order=created_at.desc&limit=25'),
      safeApi('divisions', '?select=id,name&order=name.asc')
    ]).then(function (r) {
      var tasks = r[2];
      var ids = tasks.map(function (t) { return t.id; });
      var comments = ids.length ? safeApi('project_task_comments', '?task_id=in.(' + ids.join(',') + ')&select=*&order=created_at.asc') : Promise.resolve([]);
      return comments.then(function (cm) {
        return { p: r[0][0], stages: r[1], tasks: tasks, docs: r[3], exp: r[4], closures: r[5], notes: r[6], divs: r[7], comments: cm || [] };
      });
    });
  }

  window.projectDetailPage = function (rawId) {
    var id = decodeURIComponent(rawId || '');
    shell('prj', '<div class="empty" style="padding-top:60px">Loading project...</div>', '');
    load(id).then(function (d) {
      var p = d.p;
      if (!p) {
        $('#main').innerHTML = '<div class="box"><p class="err">Project not found.</p><a class="btn o sm" href="#/projects">Back to projects</a></div>';
        return;
      }
      shell('prj', body(d), '<section class="hero">' + mark(300, '#52396F', '#43386B', 'class="bg"') + '<div class="eyebrow">' + esc(p.id) + '</div><h1>' + esc(p.name) + '</h1><p>' + esc(p.objective || p.description || '') + '</p></section>');
      bind(d);
    }).catch(function (e) {
      $('#main').innerHTML = '<div class="box"><p class="err">' + esc(e.message) + '</p></div>';
    });
  };

  function body(d) {
    var p = d.p;
    var canManage = hasRole(['admin', 'manager']);
    var isAdmin = hasRole(['admin']);
    var canEdit = hasRole(['admin', 'manager', 'loan_officer']);
    var canStaff = hasRole(STAFF);
    var canPay = hasRole(['manager', 'cashier']);
    var canRequestReversal = hasRole(['manager', 'cashier']);
    var canApproveReversal = hasRole(['manager']);
    var committed = sumOf(d.exp.filter(function (x) { return x.status === 'approved' || x.status === 'paid'; }));
    var paid = sumOf(d.exp.filter(function (x) { return x.status === 'paid'; }));
    var budget = Number(p.budget) || 0;
    var pct = budget > 0 ? Math.round(committed / budget * 100) : 0;
    var division = d.divs.filter(function (x) { return x.id === p.division_id; })[0];
    var overdue = d.tasks.filter(isLate);
    var pendingClosure = d.closures.filter(function (c) { return c.status === 'submitted'; })[0];
    var latestClosure = d.closures[0];

    var alerts = '';
    if (budget > 0 && pct >= 100) alerts += 'Committed spend is at or above 100% of budget. ';
    else if (budget > 0 && pct >= 80) alerts += 'Committed spend has reached 80% of budget. ';
    else if (budget > 0 && pct >= 70) alerts += 'Committed spend has reached 70% of budget. ';
    if (overdue.length) alerts += overdue.length + ' task(s) are overdue. ';
    if (pendingClosure) alerts += 'Closure request is awaiting management verification.';

    var kv = function (k, v) { return '<div><div class="mut" style="font-size:12px">' + k + '</div><strong>' + v + '</strong></div>'; };
    var overview = '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin-bottom:12px">' +
      kv('Reference', esc(p.id)) + kv('Status', pill(p.status)) + kv('Project manager', esc(p.owner_name || 'To be assigned')) +
      kv('Sponsor', esc(p.sponsor || '—')) + kv('Responsible department', esc(p.department || (division ? division.name : '—'))) +
      kv('Deadline', p.due_date ? fd(p.due_date) : 'To be assigned') + kv('Task progress', p.completion_pct + '%') + '</div>' +
      '<div style="background:#EEE8F4;border-radius:6px;height:10px;overflow:hidden"><div style="height:100%;width:' + Math.min(100, p.completion_pct) + '%;background:#3DBFA0"></div></div>';

    var edit = canManage ? '<details style="margin-top:14px"><summary>Edit project details</summary>' +
      '<form id="pedit" class="fbar" style="margin-top:10px;flex-wrap:wrap">' +
      '<input class="in" id="pe-owner" placeholder="Project manager" value="' + esc(p.owner_name || '') + '">' +
      '<input class="in" id="pe-sponsor" placeholder="Sponsor" value="' + esc(p.sponsor || '') + '">' +
      '<input class="in" id="pe-due" type="date" value="' + esc(p.due_date || '') + '">' +
      (isAdmin ? '<input class="in" id="pe-budget" type="number" min="0" step="0.01" value="' + budget + '" placeholder="Budget (ZMW)">' : '') +
      '<button class="btn p sm" type="submit">Save</button></form></details>' : '';

    var stageRows = d.stages.map(function (s) {
      var ts = d.tasks.filter(function (t) { return t.stage_id === s.id; });
      var done = ts.filter(function (t) { return t.status === 'completed'; }).length;
      var late = ts.some(isLate);
      var st = s.status === 'completed' ? 'completed' : late ? 'delayed' : s.status;
      return ['Stage ' + s.stage_no + '. ' + esc(s.name), pill(st), done + ' of ' + ts.length + ' tasks done'];
    });
    var milestones = table([['Milestone'], ['Status'], ['Progress']], stageRows, 'No milestones. This project was not created from a template.');

    var stageName = function (sid) { var s = d.stages.filter(function (x) { return x.id === sid; })[0]; return s ? s.name : '—'; };
    var taskRows = d.tasks.map(function (t, i) {
      var n = d.comments.filter(function (c) { return c.task_id === t.id; }).length;
      return [String(i + 1), esc(t.title) + (isLate(t) ? ' <span class="pillst o">overdue</span>' : '') + '<div class="mut" style="font-size:12px">' + esc(stageName(t.stage_id)) + '</div>',
        esc(t.expected_output || '—'), esc(t.assignee), esc(t.department || '—'), esc(t.priority || '—'), t.due_date ? fd(t.due_date) : '—', pill(t.status),
        '<button class="btn o sm ptask" data-id="' + t.id + '">Open (' + n + ')</button>'];
    });
    var taskForm = canEdit ? '<form id="ptf" class="fbar" style="margin-top:12px;flex-wrap:wrap">' +
      '<input class="in" id="pt-title" placeholder="New task" required style="flex:2;min-width:200px">' +
      (d.stages.length ? '<select class="in" id="pt-stage">' + d.stages.map(function (s) { return '<option value="' + s.id + '">' + esc(s.name) + '</option>'; }).join('') + '</select>' : '') +
      '<input class="in" id="pt-out" placeholder="Expected output">' +
      '<input class="in" id="pt-owner" placeholder="Owner" required value="' + esc(p.owner_name || '') + '">' +
      '<input class="in" id="pt-due" type="date">' +
      '<button class="btn p sm" type="submit">Add Task</button></form>' : '';
    var tasks = '<h3 style="margin-top:22px">Tasks</h3>' +
      table([['#'], ['Task'], ['Expected output'], ['Owner'], ['Department'], ['Priority'], ['Due'], ['Status'], ['']], taskRows, 'No tasks yet.') + taskForm;

    var docRows = d.docs.map(function (x) {
      var act = (x.file_path && canStaff ? '<button class="btn o sm pview" data-path="' + esc(x.file_path) + '">View</button> ' : '') +
        (canStaff ? '<label class="btn o sm" style="cursor:pointer">' + (x.file_path ? 'Replace' : 'Upload') +
          '<input type="file" class="pdoc" accept="image/*,application/pdf" style="display:none" data-id="' + x.id + '" data-folder="' + esc(x.folder) + '"></label>' : '');
      return [esc(x.folder), esc(x.document_name), x.is_required ? 'Required' : 'Optional', pill(x.status), act];
    });
    var docs = table([['Folder'], ['Document'], ['Type'], ['Status'], ['']], docRows, 'No document checklist for this project.');

    var expRows = d.exp.map(function (e) {
      var act = '';
      if (e.status === 'pending' && canManage) act += '<button class="btn p sm pexp" data-id="' + e.id + '" data-d="approved">Approve</button> <button class="btn o sm pexp" data-id="' + e.id + '" data-d="rejected">Reject</button>';
      if (e.status === 'approved' && canPay) act += '<button class="btn p sm ppaid" data-id="' + e.id + '">Mark paid</button>';
      if (e.status === 'paid' && !e.reversal_requested_at && canRequestReversal) act += '<button class="btn o sm prev" data-id="' + e.id + '">Request reversal</button>';
      if (e.status === 'paid' && e.reversal_requested_at && canApproveReversal) act += '<button class="btn p sm prevok" data-id="' + e.id + '">Approve reversal</button>';
      var refs = esc(e.expense_ref || '—') + (e.payment_ref ? '<br><span class="mut">' + esc(e.payment_ref) + '</span>' : '') +
        (e.request_id ? '<br><span class="mut">Request ' + esc(e.request_id) + '</span>' : '') +
        (e.receipt_path ? '<br><button class="btn o sm prcp" data-path="' + esc(e.receipt_path) + '">View receipt</button>' : '');
      return [fd(e.created_at), refs, esc(e.description), esc(e.payee || '—'), zmw(e.amount), esc(e.requested_by || '—'), pill(e.status), act || '—'];
    });
    var expForm = canStaff ? '<form id="pef" class="fbar" style="margin-top:12px;flex-wrap:wrap">' +
      '<input class="in" id="pe-desc" placeholder="What is the payment for?" required style="flex:2;min-width:200px">' +
      '<input class="in" id="pe-payee" placeholder="Payee">' +
      '<input class="in" id="pe-amt" type="number" min="0.01" step="0.01" placeholder="Amount (ZMW)" required>' +
      '<button class="btn p sm" type="submit">Request Payment</button></form>' : '';
    var expenses = '<h3 style="margin-top:22px">Expenditure requests</h3>' +
      table([['Date'], ['Reference'], ['Description'], ['Payee'], ['Amount (ZMW)', 1], ['Requested by'], ['Status'], ['']], expRows, 'No expenditure recorded.') + expForm;

    var closure;
    if (p.status === 'completed') {
      closure = '<p>Project closed on ' + fd(p.closed_at) + ' by ' + esc(p.closed_by || '—') + ' after management verification.</p>';
    } else if (pendingClosure) {
      var c = pendingClosure;
      closure = '<p><strong>Closure request</strong> submitted by ' + esc(c.submitted_by || '—') + ' on ' + fd(c.submitted_at) + '. Paid expenditure: ZMW ' + zmw(c.expenditure_total) + '.</p>' +
        '<ul>' + CHECKLIST.map(function (k) { return '<li>' + (c.checklist[k[0]] === true || c.checklist[k[0]] === 'true' ? '✔ ' : '✘ ') + esc(k[1]) + '</li>'; }).join('') + '</ul>' +
        (c.outstanding_issues ? '<p>Outstanding issues: ' + esc(c.outstanding_issues) + '</p>' : '') +
        (canManage ? '<div class="fbar" style="flex-wrap:wrap"><input class="in" id="pcv-c" placeholder="Verification comment (optional)" style="flex:1">' +
          '<button class="btn o sm pcv" data-id="' + c.id + '" data-d="rejected">Reject</button> ' +
          '<button class="btn p sm pcv" data-id="' + c.id + '" data-d="approved">Approve closure</button></div>' : '<p class="mut">Awaiting management verification.</p>');
    } else if (canManage) {
      closure = (latestClosure && latestClosure.status === 'rejected' ? '<p class="err">Last closure request was rejected' + (latestClosure.decision_comment ? ': ' + esc(latestClosure.decision_comment) : '') + '.</p>' : '') +
        '<p class="mut">The project closes only after the required documents are uploaded and management verifies the closure request.</p>' +
        '<form id="pcl"><div style="display:grid;gap:6px;margin-bottom:10px">' +
        CHECKLIST.map(function (k) { return '<label style="display:flex;gap:8px;align-items:center;margin:0"><input type="checkbox" class="pck" data-k="' + k[0] + '"> ' + esc(k[1]) + '</label>'; }).join('') +
        '</div><label for="pcl-out">Outstanding issues (if any)</label><input class="in" id="pcl-out">' +
        '<div class="dacts"><button class="btn p" type="submit">Submit for closure</button></div></form>';
    } else {
      closure = '<p class="mut">Closure has not been requested yet.</p>';
    }

    var notes = d.notes.length ? '<ul>' + d.notes.map(function (n) { return '<li><strong>' + fd(n.created_at) + '</strong> ' + esc(n.message) + '</li>'; }).join('') + '</ul>' : '<p class="mut">No activity yet.</p>';

    var personMap = {};
    if (p.owner_name) personMap['pm'] = { name: p.owner_name, role: 'Project manager', dept: p.department || '—', tasks: 0, done: 0 };
    if (p.sponsor) personMap['sp'] = { name: p.sponsor, role: 'Project sponsor', dept: '—', tasks: 0, done: 0 };
    d.tasks.forEach(function (t) {
      var key = 'task:' + (t.assignee || 'Unassigned');
      if (!personMap[key]) personMap[key] = { name: t.assignee || 'Unassigned', role: 'Task owner', dept: t.department || '—', tasks: 0, done: 0 };
      personMap[key].tasks++;
      if (t.status === 'completed') personMap[key].done++;
    });
    var personRows = Object.keys(personMap).map(function (k) {
      var x = personMap[k];
      return [esc(x.name), esc(x.role), esc(x.dept), String(x.tasks), String(x.done)];
    });
    var personnel = table([['Name'], ['Role on project'], ['Department'], ['Tasks', 1], ['Completed', 1]], personRows, 'No personnel assigned yet.');

    var budgetSummary = '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin-bottom:12px">' +
      kv('Budget (ZMW)', budget > 0 ? zmw(budget) : 'To be approved') + kv('Committed (ZMW)', zmw(committed)) +
      kv('Paid (ZMW)', zmw(paid)) + kv('Remaining (ZMW)', budget > 0 ? zmw(Math.max(0, budget - committed)) : '—') + '</div>';

    var closureRows = d.closures.map(function (c) {
      return [fd(c.submitted_at), esc(c.submitted_by || '—'), pill(c.status), esc(c.decided_by || '—'), esc(c.decision_comment || '—')];
    });
    var pendingExp = d.exp.filter(function (e) { return e.status === 'pending'; }).length;
    var rejectedExp = d.exp.filter(function (e) { return e.status === 'rejected'; }).length;
    var approvals = '<p class="mut">Expenditure: ' + pendingExp + ' pending, ' + d.exp.filter(function (e) { return e.status === 'approved' || e.status === 'paid'; }).length + ' approved, ' + rejectedExp + ' rejected.</p>' +
      table([['Submitted'], ['Submitted by'], ['Status'], ['Decided by'], ['Comment']], closureRows, 'No closure requests yet.');

    var reqDocs = d.docs.filter(function (x) { return x.is_required; });
    var reqUploaded = reqDocs.filter(function (x) { return !!x.file_path; }).length;
    var stagesDone = d.stages.filter(function (s) { return s.status === 'completed'; }).length;
    var doneTasks = d.tasks.filter(function (t) { return t.status === 'completed'; }).length;
    var progress = table([['Measure'], ['Result', 1]], [
      ['Overall completion', p.completion_pct + '%'],
      ['Milestones completed', stagesDone + ' of ' + d.stages.length],
      ['Tasks completed', doneTasks + ' of ' + d.tasks.length],
      ['Overdue tasks', String(overdue.length)],
      ['Required documents uploaded', reqUploaded + ' of ' + reqDocs.length],
      ['Committed spend', budget > 0 ? pct + '% of budget' : 'No budget set']
    ], 'No progress data yet.');

    return '<div class="box" style="margin-top:-28px;position:relative">' +
      (alerts ? '<div class="err" style="margin:0 0 16px">' + alerts + '</div>' : '') +
      '<p><a href="#/projects">← All projects</a></p>' +
      '<h2>Project Overview</h2>' + overview + edit +
      '<h2 style="margin-top:22px">Tasks and Milestones</h2>' + milestones + tasks +
      '<h2 style="margin-top:22px">Assigned Personnel</h2>' + personnel +
      '<h2 style="margin-top:22px">Project Budget</h2>' + budgetSummary + expenses +
      '<h2 style="margin-top:22px">Documents and Attachments</h2>' + docs +
      '<h2 style="margin-top:22px">Approvals and Decisions</h2>' + approvals +
      '<h2 style="margin-top:22px">Progress Reports</h2>' + progress +
      '<h2 style="margin-top:22px">Project Closure</h2>' + closure +
      '<h2 style="margin-top:22px">Notifications and Activity</h2>' + notes +
      '</div><dialog id="pmd" style="width:min(680px,95vw)"></dialog>';
  }

  function bind(d) {
    var p = d.p, id = p.id, m = $('#main');
    var canEdit = hasRole(['admin', 'manager', 'loan_officer']);
    var canStaff = hasRole(STAFF);

    if ($('#pedit')) $('#pedit').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var data = { owner_name: $('#pe-owner').value.trim(), sponsor: $('#pe-sponsor').value.trim() || null, due_date: $('#pe-due').value || null };
      if ($('#pe-budget')) data.budget = +$('#pe-budget').value || 0;
      api('projects', '?id=eq.' + enc(id), json('PATCH', data)).then(function () { projectDetailPage(id); }).catch(fail);
    });

    if ($('#ptf')) $('#ptf').addEventListener('submit', function (ev) {
      ev.preventDefault();
      api('project_tasks', '', json('POST', {
        project_id: id,
        stage_id: $('#pt-stage') ? (+$('#pt-stage').value || null) : null,
        title: $('#pt-title').value.trim(),
        expected_output: $('#pt-out').value.trim() || null,
        assignee: $('#pt-owner').value.trim(),
        due_date: $('#pt-due').value || null,
        status: 'pending',
        priority: 'medium'
      })).then(function () { projectDetailPage(id); }).catch(fail);
    });

    m.querySelectorAll('.pdoc').forEach(function (inp) {
      inp.onchange = function () {
        var f = inp.files[0];
        if (!f) return;
        uploadDoc('projects/' + id + '/' + slug(inp.dataset.folder), f).then(function (path) {
          return api('project_documents', '?id=eq.' + inp.dataset.id, json('PATCH', { status: 'uploaded', file_path: path, uploaded_by: USER, uploaded_at: new Date().toISOString() }));
        }).then(function () { projectDetailPage(id); }).catch(fail);
      };
    });
    m.querySelectorAll('.pview').forEach(function (b) {
      b.onclick = function () { signedUrl(b.dataset.path).then(function (u) { window.open(u, '_blank'); }).catch(fail); };
    });

    m.querySelectorAll('.ptask').forEach(function (b) {
      b.onclick = function () {
        var t = d.tasks.filter(function (x) { return x.id === +b.dataset.id; })[0];
        if (!t) return;
        var dl = dialog('pmd');
        var cm = d.comments.filter(function (c) { return c.task_id === t.id; });
        dl.innerHTML = '<form method="dialog" id="pmdf"><h2>' + esc(t.title) + '</h2>' +
          (t.expected_output ? '<p class="mut">Expected output: ' + esc(t.expected_output) + '</p>' : '') +
          (canEdit ? '<label for="td-st">Status</label><select class="in" id="td-st">' + opts(TASK_STATUS, t.status) + '</select>' +
            '<label for="td-owner">Owner</label><input class="in" id="td-owner" value="' + esc(t.assignee) + '">' +
            '<label for="td-due">Deadline</label><input class="in" id="td-due" type="date" value="' + esc(t.due_date || '') + '">' +
            '<label for="td-pr">Priority</label><select class="in" id="td-pr">' + opts(PRIORITY, t.priority) + '</select>'
            : '<p>Status: ' + pill(t.status) + ' · Owner: ' + esc(t.assignee) + '</p>') +
          '<h3 style="margin-top:14px">Comments</h3>' +
          (cm.length ? '<ul>' + cm.map(function (c) { return '<li><strong>' + esc(c.author || '—') + '</strong> · ' + fd(c.created_at) + '<br>' + esc(c.body) + '</li>'; }).join('') + '</ul>' : '<p class="mut">No comments yet.</p>') +
          (canStaff ? '<label for="td-cm">Add comment</label><input class="in" id="td-cm" placeholder="Update, blocker or evidence reference">' : '') +
          '<div class="dacts"><button class="btn o" type="button" id="td-x">Close</button>' +
          ((canEdit || canStaff) ? '<button class="btn p" type="submit">Save</button>' : '') + '</div></form>';
        $('#td-x').onclick = function () { dl.close(); };
        $('#pmdf').addEventListener('submit', function (ev) {
          ev.preventDefault();
          var jobs = [];
          if (canEdit) jobs.push(api('project_tasks', '?id=eq.' + t.id, json('PATCH', {
            status: $('#td-st').value, assignee: $('#td-owner').value.trim(), due_date: $('#td-due').value || null, priority: $('#td-pr').value
          })));
          var c = $('#td-cm') && $('#td-cm').value.trim();
          if (c) jobs.push(api('project_task_comments', '', json('POST', { task_id: t.id, author: USER, body: c })));
          Promise.all(jobs).then(function () { dl.close(); projectDetailPage(id); }).catch(fail);
        });
        dl.showModal();
      };
    });

    if ($('#pef')) $('#pef').addEventListener('submit', function (ev) {
      ev.preventDefault();
      api('project_expenses', '', json('POST', {
        project_id: id, description: $('#pe-desc').value.trim(), payee: $('#pe-payee').value.trim() || null,
        amount: +$('#pe-amt').value, requested_by: USER, status: 'pending'
      })).then(function () { projectDetailPage(id); }).catch(fail);
    });

    m.querySelectorAll('.pexp').forEach(function (b) {
      b.onclick = function () {
        var comment = null;
        if (b.dataset.d === 'rejected') {
          comment = prompt('Reason for rejection (optional):', '');
          if (comment === null) return;
        }
        rpc('decide_project_expense', { p_id: +b.dataset.id, p_decision: b.dataset.d, p_comment: comment || null })
          .then(function () { projectDetailPage(id); })
          .catch(function (e) {
            if (!/would exceed the project budget/.test(e.message)) return fail(e);
            if (!hasRole(['admin'])) {
              return alert('This expenditure would exceed the project budget. Raise the budget first, or ask an admin to approve it with a budget override.');
            }
            var reason = prompt('This expenditure exceeds the project budget. Enter the written reason for the override (at least 10 characters):', '');
            if (reason === null) return;
            reason = reason.trim();
            if (reason.length < 10) return alert('A budget override needs a reason of at least 10 characters.');
            return rpc('admin_override_expense', { p_id: +b.dataset.id, p_reason: reason })
              .then(function () { projectDetailPage(id); });
          })
          .catch(fail);
      };
    });
    m.querySelectorAll('.prcp').forEach(function (b) {
      b.onclick = function () { signedUrl(b.dataset.path).then(function (u) { window.open(u, '_blank'); }).catch(fail); };
    });
    m.querySelectorAll('.prev').forEach(function (b) {
      b.onclick = function () {
        var reason = prompt('Reverse this paid expenditure. Enter the written reason (at least 10 characters):', '');
        if (reason === null) return;
        reason = reason.trim();
        if (reason.length < 10) return alert('A reversal needs a reason of at least 10 characters.');
        rpc('request_expense_reversal', { p_id: +b.dataset.id, p_reason: reason })
          .then(function () { projectDetailPage(id); }).catch(fail);
      };
    });
    m.querySelectorAll('.prevok').forEach(function (b) {
      b.onclick = function () {
        if (!confirm('Approve the reversal of this paid expenditure? It will stop counting towards project spend.')) return;
        rpc('approve_expense_reversal', { p_id: +b.dataset.id })
          .then(function () { projectDetailPage(id); }).catch(fail);
      };
    });
    m.querySelectorAll('.ppaid').forEach(function (b) {
      b.onclick = function () {
        var pay = function (receiptPath) {
          return rpc('mark_project_expense_paid', { p_id: +b.dataset.id, p_receipt_path: receiptPath || null })
            .then(function () { projectDetailPage(id); });
        };
        if (!confirm('Attach a receipt? OK to choose a file, Cancel to mark paid without one.')) return pay(null).catch(fail);
        var inp = document.createElement('input');
        inp.type = 'file';
        inp.accept = 'image/*,application/pdf';
        inp.onchange = function () {
          var f = inp.files[0];
          if (!f) return;
          uploadDoc('projects/' + id + '/receipts', f).then(pay).catch(fail);
        };
        inp.click();
      };
    });

    if ($('#pcl')) $('#pcl').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var ck = {};
      m.querySelectorAll('.pck').forEach(function (c) { ck[c.dataset.k] = c.checked; });
      rpc('request_project_closure', { p_project_id: id, p_checklist: ck, p_outstanding: $('#pcl-out').value.trim() || null })
        .then(function () { projectDetailPage(id); }).catch(fail);
    });
    m.querySelectorAll('.pcv').forEach(function (b) {
      b.onclick = function () {
        var cmt = $('#pcv-c') ? $('#pcv-c').value.trim() : '';
        rpc('decide_project_closure', { p_id: +b.dataset.id, p_decision: b.dataset.d, p_comment: cmt || null })
          .then(function () { projectDetailPage(id); }).catch(fail);
      };
    });
  }

  /* New project from a reusable template (used by the Projects page) */
  window.newProjectFromTemplate = function () {
    Promise.all([
      safeApi('project_templates', '?is_active=eq.true&select=id,name,description&order=name.asc'),
      safeApi('divisions', '?select=id,name&order=name.asc')
    ]).then(function (r) {
      var tpls = r[0], divs = r[1];
      if (!tpls.length) { alert('No active project templates. Ask an admin to add one.'); return; }
      var dl = dialog('pmt');
      dl.innerHTML = '<form method="dialog" id="pmtf"><h2>New Project from Template</h2>' +
        '<label for="pt-tpl">Template</label><select class="in" id="pt-tpl">' + tpls.map(function (t) { return '<option value="' + esc(t.id) + '">' + esc(t.name) + '</option>'; }).join('') + '</select>' +
        '<label for="pt-name">Project name</label><input class="in" id="pt-name" required>' +
        '<label for="pt-obj">Objective</label><input class="in" id="pt-obj">' +
        '<label for="pt-owner2">Project manager</label><input class="in" id="pt-owner2" value="To be assigned">' +
        '<label for="pt-sponsor">Sponsor</label><input class="in" id="pt-sponsor" value="CEO">' +
        '<label for="pt-div">Division</label><select class="in" id="pt-div">' + divs.map(function (x) { return '<option value="' + esc(x.id) + '"' + (x.id === 'corporate' ? ' selected' : '') + '>' + esc(x.name) + '</option>'; }).join('') + '</select>' +
        '<label for="pt-dept">Responsible department</label><input class="in" id="pt-dept">' +
        '<label for="pt-budget">Budget (ZMW, 0 = to be approved)</label><input class="in" id="pt-budget" type="number" min="0" step="0.01" value="0">' +
        '<label for="pt-due2">Deadline (leave blank = to be assigned)</label><input class="in" id="pt-due2" type="date">' +
        '<div class="dacts"><button class="btn o" type="button" id="pt-x">Cancel</button><button class="btn p" type="submit">Create</button></div></form>';
      $('#pt-x').onclick = function () { dl.close(); };
      $('#pmtf').addEventListener('submit', function (ev) {
        ev.preventDefault();
        rpc('create_project_from_template', {
          p_template_id: $('#pt-tpl').value, p_name: $('#pt-name').value.trim(), p_owner: $('#pt-owner2').value.trim() || 'To be assigned',
          p_sponsor: $('#pt-sponsor').value.trim() || null, p_division: $('#pt-div').value, p_department: $('#pt-dept').value.trim() || null,
          p_objective: $('#pt-obj').value.trim() || null, p_budget: +$('#pt-budget').value || 0, p_due_date: $('#pt-due2').value || null
        }).then(function (proj) {
          dl.close();
          location.hash = '#/project/' + enc(proj.id);
        }).catch(fail);
      });
      dl.showModal();
    }).catch(fail);
  };
})();
