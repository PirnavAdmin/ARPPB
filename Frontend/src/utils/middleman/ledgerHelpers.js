/**
 * Ledger Helpers for calculating balances and accounting entries
 */

/**
 * Recompute party-wise outstanding balances chronologically while preserving display order
 * Convention:
 * - Farmer Purchases: Credit to Farmer (Middleman owes Farmer, Payable increase)
 * - Vendor/Customer Sales: Debit to Buyer (Buyer owes Middleman, Receivable increase)
 * Settlements reduce the balance of the related transaction.
 */
export const computeLedgerRunningBalances = (entries = []) => {
  const balances = new Map();
  const result = new Array(entries.length);
  const chronologicalEntries = entries
    .map((entry, index) => ({ entry, index }))
    .sort((a, b) => {
      const aDate = Date.parse(a.entry.date || '') || 0;
      const bDate = Date.parse(b.entry.date || '') || 0;
      if (aDate !== bDate) return aDate - bDate;

      const aId = Number(a.entry.id);
      const bId = Number(b.entry.id);
      if (Number.isFinite(aId) && Number.isFinite(bId) && aId !== bId) {
        return aId - bId;
      }

      return a.index - b.index;
    });

  for (const { entry, index } of chronologicalEntries) {
    const debit = Number(entry.debit) || 0;
    const credit = Number(entry.credit) || 0;
    const partyCategory = String(entry.partyCategory || '').trim().toLowerCase();
    const partyId = String(entry.partyId || entry.partyName || '').trim().toLowerCase();
    const partyKey = `${partyCategory}:${partyId}`;
    const movement = debit - credit;
    const settled = Math.min(
      Math.abs(movement),
      Math.max(0, Number(entry.settledAmount) || 0)
    );
    const outstandingMovement =
      movement - Math.sign(movement) * settled;
    const running = (balances.get(partyKey) || 0) + outstandingMovement;
    balances.set(partyKey, running);
    result[index] = {
      ...entry,
      runningBalance: running,
    };
  }

  return result;
};

