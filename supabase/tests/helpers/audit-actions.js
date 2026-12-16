const fs = require('fs');
const path = require('path');

// Test-only helper for rollback/reapply tests. Historical migrations (038, 039) add an audit_log_action_check
// with the action list that existed when they were written. Later migrations (044, 059) add actions, and the
// rows they write fail the historical list on reapply. Production keeps the current list; this helper swaps only
// the action list inside a historical reapply, so the reapplied constraint is still validated against all rows.
// Migration files are not changed.
const repo = path.resolve(__dirname, '..', '..', '..');

const currentActionList = () => {
  const sql = fs.readFileSync(path.join(repo, 'supabase', 'migrations', '059_positions_management.sql'), 'utf8');
  const m = sql.match(/audit_log_action_check\s+check\s*\(action in \(([^)]*)\)\)/);
  if (!m) throw new Error('current audit_log_action_check not found in 059');
  return m[1];
};

// Global: rollback files contain the constraint twice (NOT VALID branch and plain branch).
const withCurrentAuditActions = (historicalSql) =>
  historicalSql.replace(/(audit_log_action_check\s+check\s*\(action in \()[^)]*(\)\))/g,
    (_, head, tail) => head + currentActionList() + tail);

module.exports = { withCurrentAuditActions, currentActionList };
