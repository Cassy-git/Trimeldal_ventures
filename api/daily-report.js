const SB_URL = process.env.SUPABASE_URL || 'https://ajcayoluzoythuguhifk.supabase.co';
const SB_SERVICE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || '';
const RESEND_KEY = process.env.RESEND_API_KEY || '';
const FROM_EMAIL = process.env.REPORT_FROM_EMAIL || 'Trimeldal Loans <onboarding@resend.dev>';
const RECIPIENTS = (process.env.REPORT_RECIPIENTS || 'chilambecastrol2@gmail.com,fridahchishimba25@gmail.com')
  .split(',')
  .map((s) => s.trim())
  .filter(Boolean);

function zmw(n) {
  return Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

async function sbGet(path, token) {
  const r = await fetch(`${SB_URL}/rest/v1/${path}`, {
    headers: {
      apikey: token,
      Authorization: `Bearer ${token}`
    }
  });
  if (!r.ok) throw new Error(`Supabase query failed (${r.status}) on ${path}`);
  return r.json();
}

async function authorize(req) {
  const auth = req.headers.authorization || '';
  if (process.env.CRON_SECRET && auth === `Bearer ${process.env.CRON_SECRET}`) return true;
  if (req.headers['x-vercel-cron'] === '1' && !process.env.CRON_SECRET) return true;
  if (auth.startsWith('Bearer ') && SB_SERVICE_KEY) {
    const jwt = auth.slice(7);
    const uRes = await fetch(`${SB_URL}/auth/v1/user`, {
      headers: { apikey: SB_SERVICE_KEY, Authorization: `Bearer ${jwt}` }
    });
    if (uRes.ok) {
      const user = await uRes.json();
      const rows = await sbGet(`staff?user_id=eq.${encodeURIComponent(user.id)}&select=role,is_active`, SB_SERVICE_KEY);
      if (rows.length && rows[0].is_active !== false && ['admin', 'manager'].includes(rows[0].role)) return true;
    }
  }
  return false;
}

module.exports = async function handler(req, res) {
  try {
    if (!SB_SERVICE_KEY) {
      return res.status(500).json({ error: 'Missing SUPABASE_SERVICE_ROLE_KEY environment variable in Vercel.' });
    }
    const ok = await authorize(req);
    if (!ok) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    const [loans, repayments, cashbook] = await Promise.all([
      sbGet('loans?select=id,client_id,loan_date,principal,rate,weeks,status,penalty_accrued', SB_SERVICE_KEY),
      sbGet('repayments?select=loan_id,amount,method,paid_on', SB_SERVICE_KEY),
      sbGet('cashbook_entries?select=entry_date,entry_type,amount,method', SB_SERVICE_KEY).catch(() => [])
    ]);

    const nowCat = new Date(Date.now() + 2 * 3600 * 1000);
    const todayStr = nowCat.toISOString().slice(0, 10);
    const yestCat = new Date(nowCat.getTime() - 86400000);
    const yestStr = yestCat.toISOString().slice(0, 10);

    // Cashbook balances by method
    const balances = { Cash: 0, 'Mobile Money': 0, 'Bank Transfer': 0 };
    for (const e of cashbook) {
      const m = balances[e.method] !== undefined ? e.method : 'Cash';
      balances[m] += Number(e.amount || 0);
    }
    const totalAvailable = balances.Cash + balances['Mobile Money'] + balances['Bank Transfer'];

    // Yesterday's collections & disbursements
    const yestRep = repayments.filter((r) => r.paid_on === yestStr);
    const yestCollTotal = yestRep.reduce((a, r) => a + Number(r.amount || 0), 0);
    const yestDisb = loans.filter((l) => l.loan_date === yestStr && !['draft', 'rejected'].includes(l.status));
    const yestDisbTotal = yestDisb.reduce((a, l) => a + Number(l.principal || 0), 0);

    // Portfolio summary
    const paidByLoan = {};
    for (const r of repayments) {
      paidByLoan[r.loan_id] = (paidByLoan[r.loan_id] || 0) + Number(r.amount || 0);
    }
    let activeCount = 0;
    let totalOut = 0;
    let overdueCount = 0;
    let overdueOut = 0;
    let pendingApprovals = 0;

    for (const l of loans) {
      if (['submitted', 'assessed'].includes(l.status)) pendingApprovals++;
      const total = Number(l.principal || 0) * (1 + (Number(l.rate || 10) / 100) * Number(l.weeks || 1)) + Number(l.penalty_accrued || 0);
      const paid = paidByLoan[l.id] || 0;
      const out = Math.max(0, total - paid);
      const isLive = ['active', 'disbursed', 'overdue'].includes(l.status || 'active');
      if (isLive && out > 0.01) {
        activeCount++;
        totalOut += out;
        const inst = total / Math.max(1, Number(l.weeks || 1));
        const days = Math.floor((new Date(todayStr) - new Date(l.loan_date)) / 86400000);
        const wk = Math.max(0, Math.min(Number(l.weeks || 1), Math.floor(days / 7)));
        if (paid + 0.01 < inst * wk) {
          overdueCount++;
          overdueOut += out;
        }
      }
    }

    const parPct = totalOut > 0 ? Math.round((overdueOut / totalOut) * 100) : 0;
    const subject = `Trimeldal Daily 07:00 Report (${todayStr}) — Cash ZMW ${zmw(balances.Cash)} | Mobile ZMW ${zmw(balances['Mobile Money'])}`;

    const html = `
      <div style="font-family:Arial,sans-serif;color:#261339;max-width:620px;margin:0 auto;padding:20px">
        <div style="background:#3B1F5B;color:#fff;padding:20px 24px;border-radius:12px 12px 0 0">
          <div style="font-size:11px;letter-spacing:2px;color:#5FD8BB;font-weight:bold">TRIMELDAL VENTURES LIMITED</div>
          <h1 style="margin:6px 0 0;font-size:22px">Daily 07:00 Morning Report</h1>
          <p style="margin:4px 0 0;color:#E3D6F0;font-size:13px">${todayStr} (07:00 CAT)</p>
        </div>
        <div style="border:1px solid #DDD3E8;border-top:0;padding:20px 24px;border-radius:0 0 12px 12px">
          <h2 style="font-size:16px;margin:0 0 10px">Available Balances</h2>
          <table style="width:100%;border-collapse:collapse;font-size:14px;margin-bottom:18px">
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Cash Available</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(balances.Cash)}</td></tr>
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Mobile Money</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(balances['Mobile Money'])}</td></tr>
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Bank Transfer</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(balances['Bank Transfer'])}</td></tr>
            <tr style="background:#F1ECF7"><td style="padding:8px;font-weight:bold">Total Available Liquidity</td><td style="padding:8px;text-align:right;font-weight:bold">ZMW ${zmw(totalAvailable)}</td></tr>
          </table>

          <h2 style="font-size:16px;margin:0 0 10px">Yesterday (${yestStr})</h2>
          <table style="width:100%;border-collapse:collapse;font-size:14px;margin-bottom:18px">
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Collections (${yestRep.length} receipts)</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(yestCollTotal)}</td></tr>
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Disbursements (${yestDisb.length} loans)</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(yestDisbTotal)}</td></tr>
          </table>

          <h2 style="font-size:16px;margin:0 0 10px">Portfolio Snapshot</h2>
          <table style="width:100%;border-collapse:collapse;font-size:14px">
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Active Loans</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">${activeCount}</td></tr>
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Total Outstanding</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold">ZMW ${zmw(totalOut)}</td></tr>
            <tr><td style="padding:8px;border-bottom:1px solid #EFE9F5">Overdue Loans (${parPct}% PAR)</td><td style="padding:8px;border-bottom:1px solid #EFE9F5;text-align:right;font-weight:bold;color:#B3261E">${overdueCount} (ZMW ${zmw(overdueOut)})</td></tr>
            <tr><td style="padding:8px">Pending Loan Approvals</td><td style="padding:8px;text-align:right;font-weight:bold">${pendingApprovals}</td></tr>
          </table>
        </div>
      </div>
    `;

    if (!RESEND_KEY) {
      return res.status(200).json({
        sent: false,
        reason: 'Missing RESEND_API_KEY in Vercel environment variables. Preview generated.',
        recipients: RECIPIENTS,
        subject,
        summary: { balances, totalAvailable, yestCollTotal, yestDisbTotal, activeCount, totalOut, overdueCount, overdueOut, parPct, pendingApprovals }
      });
    }

    const sent = [];
    const failed = [];
    for (const to of RECIPIENTS) {
      const emailRes = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${RESEND_KEY}`,
          'Content-Type': 'application/json'
        },
        body: JSON.stringify({
          from: FROM_EMAIL,
          to: [to],
          subject,
          html
        })
      });
      const emailData = await emailRes.json();
      if (emailRes.ok) {
        sent.push({ to, id: emailData.id });
      } else {
        failed.push({ to, error: emailData.message || 'Send failed' });
      }
    }

    if (!sent.length) {
      return res.status(502).json({ error: failed.map((f) => `${f.to}: ${f.error}`).join('; '), failed });
    }

    return res.status(200).json({ sent: true, delivered: sent, failed, subject });
  } catch (err) {
    return res.status(500).json({ error: err.message || 'Failed to generate daily report' });
  }
};
