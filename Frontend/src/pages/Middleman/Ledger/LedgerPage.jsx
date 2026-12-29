import React, { useMemo, useEffect, useState } from 'react';
import {
  ShoppingCart,
  TrendingUp,
  Factory,
  ArrowUpRight,
  ArrowDownLeft,
  CheckCircle2,
  AlertCircle,
  Award,
} from 'lucide-react';
import { toast } from 'sonner';
import { useMiddleman } from '../../../context/middleman';
import { computeLedgerRunningBalances } from '../../../utils/middleman/ledgerHelpers';
import { formatCurrency } from '../../../utils/formatCurrency';
import SharedMyLedger from '../../../components/shared/ledger/MyLedger';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { CardGridSkeleton, TableSkeletonBody } from '../components/common/LoadingState';
import { ConfirmDialog } from '../components/common/ConfirmDialog';

const MIDDLEMAN_SUB_LEDGER_TABS = [
  {
    id: 'All',
    label: 'All Journal Entries (Party-Wise Balances)',
  },
  {
    id: 'Payables',
    label: 'Farmer & Logistics Payables (Producers & Transporters)',
  },
  {
    id: 'Receivables',
    label: 'Buyer Receivables Sub-Ledger (Vendors & Customers)',
  },
];

export const LedgerPage = () => {
  const {
    ledger,
    ledgerSummary,
    loadingStates,
    hasLoadedLists,
    settleLedgerEntry,
    deleteLedgerEntry,
    refreshLedger,
    dashboardMetrics,
  } = useMiddleman();

  const [deletingLedger, setDeletingLedger] = useState(null);

  useEffect(() => {
    refreshLedger?.();
  }, [refreshLedger]);

  // Recompute running balances dynamically using existing Middleman ledger helper
  const balancedLedger = useMemo(() => {
    return computeLedgerRunningBalances(ledger).map((item) => ({
      ...item,
      numericId: item.id,
      raw: item,
      id: item.ledgerId || String(item.id),
      category:
        item.category ||
        (item.partyCategory === 'Farmer'
          ? 'Farmer Purchase'
          : item.partyCategory === 'Vendor'
            ? 'Vendor Sale'
            : 'Customer Sale'),
      subLedgerGroup:
        item.subLedgerGroup ||
        (['Farmer', 'Logistics', 'Transporter', 'Service Provider'].includes(item.partyCategory)
          ? 'Payables'
          : 'Receivables'),
      balanceLabel:
        item.balanceLabel ||
        (['Farmer', 'Logistics', 'Transporter', 'Service Provider'].includes(item.partyCategory)
          ? 'Payable Due'
          : 'Receivable Due'),
    }));
  }, [ledger]);

  // 8 Standardized Summary KPI Cards matching the common enterprise Ledger layout
  const summaryCards = useMemo(() => {
    const baseMetrics = dashboardMetrics || {};
    const apiSum = !hasLoadedLists && ledgerSummary ? ledgerSummary : {};
    const totalPurchaseValue = Number(hasLoadedLists ? baseMetrics.totalPurchaseValue : (apiSum.totalPurchaseValue ?? baseMetrics.totalPurchaseValue ?? 0));
    const totalSalesValue = Number(hasLoadedLists ? baseMetrics.totalSalesValue : (apiSum.totalSalesValue ?? baseMetrics.totalSalesValue ?? 0));
    const totalCogs = baseMetrics.totalCogs ?? 0;
    const cogsComplete = baseMetrics.cogsComplete ?? true;
    const expectedPayables = Number(hasLoadedLists ? baseMetrics.expectedPayables : (apiSum.expectedPayables ?? apiSum.totalPayables ?? baseMetrics.expectedPayables ?? 0));
    const expectedReceivables = Number(hasLoadedLists ? baseMetrics.expectedReceivables : (apiSum.expectedReceivables ?? apiSum.totalReceivables ?? baseMetrics.expectedReceivables ?? 0));
    const amountReceived = Number(hasLoadedLists ? baseMetrics.amountReceived : (apiSum.amountReceived ?? baseMetrics.amountReceived ?? 0));
    const netOutstanding = Number(hasLoadedLists ? baseMetrics.netOutstanding : (apiSum.netOutstanding ?? (expectedReceivables - expectedPayables)));
    const grossProfit = baseMetrics.grossProfit ?? 0;

    return [
      {
        title: '1. Total Purchases',
        value: formatCurrency(totalPurchaseValue),
        subtitle: 'Confirmed farmer procurement stock',
        icon: ShoppingCart,
      },
      {
        title: '2. Total Sales',
        value: formatCurrency(totalSalesValue),
        subtitle: 'Confirmed vendor & customer billing',
        icon: TrendingUp,
      },
      {
        title: '3. Cost of Goods Sold',
        value: cogsComplete ? formatCurrency(totalCogs) : 'Incomplete',
        subtitle: cogsComplete
          ? 'FIFO allocated batch procurement cost'
          : 'Missing batch stock or cost for confirmed sales',
        icon: Factory,
      },
      {
        title: '4. Total Payables',
        value: formatCurrency(expectedPayables),
        subtitle: 'Unsettled dues owed to Farmers',
        icon: ArrowUpRight,
      },
      {
        title: '5. Total Receivables',
        value: formatCurrency(expectedReceivables),
        subtitle: 'Pending dues from Vendors & Customers',
        icon: ArrowDownLeft,
      },
      {
        title: '6. Amount Received',
        value: formatCurrency(amountReceived),
        subtitle: 'Realized inward cash receipts',
        icon: CheckCircle2,
      },
      {
        title: '7. Net Position',
        value: formatCurrency(netOutstanding),
        subtitle: 'Receivables minus Payables balance',
        icon: AlertCircle,
      },
      {
        title: '8. Gross Profit',
        value: cogsComplete ? formatCurrency(grossProfit) : 'Unavailable',
        subtitle: cogsComplete
          ? 'Net trading profit margin'
          : 'Cannot calculate until all confirmed sales are costed',
        icon: Award,
      },
    ];
  }, [dashboardMetrics, ledgerSummary, hasLoadedLists]);

  const handleQuickSettle = async (entry, amount, extra = {}) => {
    const id = entry.numericId ?? entry.id ?? entry.raw?.id ?? entry.ledgerId;
    if (!id || !amount || amount <= 0) return;
    return await settleLedgerEntry(id, amount, { ...extra, id: entry.numericId ?? entry.id ?? entry.raw?.id });
  };

  if (loadingStates?.ledger && ledger.length === 0) {
    return (
      <div className="space-y-6">
        <MiddlemanPageHeader
          title="My Financial Ledger & Account Statements"
          subtitle="Double-entry financial accounting across Farmer Payables, Vendor & Customer Receivables, and Cash Settlements"
        />
        <CardGridSkeleton count={8} columnsClass="grid-cols-2 sm:grid-cols-4 gap-3.5" />
        <div className="w-full overflow-x-auto rounded-2xl border border-[#E2E8F0] bg-white shadow-xs">
          <table className="w-full text-left border-collapse">
            <thead>
              <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
                {['Ledger ID', 'Date', 'Party', 'Category', 'Original', 'Settled', 'Balance', 'Status', 'Action'].map((h) => (
                  <th key={h} className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider">{h}</th>
                ))}
              </tr>
            </thead>
            <TableSkeletonBody columns={9} rows={6} />
          </table>
        </div>
      </div>
    );
  }

  return (
    <>
      <SharedMyLedger
        portal="middleman"
        title="My Financial Ledger & Account Statements"
        subtitle="Double-entry financial accounting across Farmer Payables, Vendor & Customer Receivables, and Cash Settlements"
        entries={balancedLedger}
        summaryCards={summaryCards}
        subLedgerTabs={MIDDLEMAN_SUB_LEDGER_TABS}
        ledgerCategories={[
          'Farmer Purchase',
          'Transportation Charges',
          'Loading / Weighing Charges',
          'Other Miscellaneous Charges',
          'Logistics Expense',
          'Vendor Sale',
          'Customer Sale',
        ]}
        partyCategories={['Farmer', 'Logistics', 'Vendor', 'Customer']}
        statusOptions={['Paid', 'Settled', 'Partially Paid', 'Partial', 'Unpaid', 'Pending', 'Overdue', 'Cancelled']}
        showProcessingExpenses={false}
        canSettleRow={(row) => (Number(row.outstandingAmount) || 0) > 0 && row.status !== 'Paid' && row.status !== 'Cancelled'}
        onQuickSettleRow={handleQuickSettle}
        canDeleteRow={(row) =>
          (Number(row.settledAmount) || 0) <= 0 &&
          row.status !== 'Paid' &&
          !/^(PUR|SAL|CUS-SAL)-/i.test(String(row.transactionId || ''))
        }
        onDeleteRow={(row) => setDeletingLedger(row)}
        exportFilePrefix="Middleman_Ledger"
      />

      <ConfirmDialog
        isOpen={Boolean(deletingLedger)}
        title="Delete Manual Ledger Entry"
        message={`Delete ledger entry ${deletingLedger?.ledgerId || deletingLedger?.id || ''}? Settled or trade-linked vouchers cannot be deleted.`}
        confirmLabel="Delete Entry"
        isDanger
        onCancel={() => setDeletingLedger(null)}
        onConfirm={async () => {
          const target = deletingLedger;
          setDeletingLedger(null);
          if (!target) return;
          try {
            const id = target.numericId ?? target.raw?.id ?? target.id ?? target.ledgerId;
            await deleteLedgerEntry(id);
            toast.success('Ledger entry deleted.');
          } catch (err) {
            toast.error(err?.response?.data?.message || err?.message || 'Unable to delete ledger entry.');
          }
        }}
      />
    </>
  );
};

export default LedgerPage;
