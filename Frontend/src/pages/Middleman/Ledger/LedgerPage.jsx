import React, { useMemo, useEffect } from 'react';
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
import { useMiddleman } from '../../../context/middleman';
import { computeLedgerRunningBalances } from '../../../utils/middleman/ledgerHelpers';
import { formatCurrency } from '../../../utils/formatCurrency';
import SharedMyLedger from '../../../components/shared/ledger/MyLedger';

const MIDDLEMAN_SUB_LEDGER_TABS = [
  {
    id: 'All',
    label: 'All Journal Entries (Party-Wise Balances)',
  },
  {
    id: 'Payables',
    label: 'Farmer Payables Sub-Ledger (Producers)',
  },
  {
    id: 'Receivables',
    label: 'Buyer Receivables Sub-Ledger (Vendors & Customers)',
  },
];

export const LedgerPage = () => {
  const { ledger, settleLedgerEntry, refreshLedger, dashboardMetrics } = useMiddleman();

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
        item.subLedgerGroup || (item.partyCategory === 'Farmer' ? 'Payables' : 'Receivables'),
      balanceLabel:
        item.balanceLabel || (item.partyCategory === 'Farmer' ? 'Payable Due' : 'Receivable Due'),
    }));
  }, [ledger]);

  // 8 Standardized Summary KPI Cards matching the common enterprise Ledger layout
  const summaryCards = useMemo(() => {
    const {
      totalPurchaseValue = 0,
      totalSalesValue = 0,
      totalCogs = 0,
      cogsComplete = true,
      expectedPayables = 0,
      expectedReceivables = 0,
      amountReceived = 0,
      netOutstanding = 0,
      grossProfit = 0,
    } = dashboardMetrics || {};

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
  }, [dashboardMetrics]);

  const handleQuickSettle = async (entry, amount, extra = {}) => {
    const id = entry.numericId ?? entry.id ?? entry.raw?.id ?? entry.ledgerId;
    if (!id || !amount || amount <= 0) return;
    return await settleLedgerEntry(id, amount, { ...extra, id: entry.numericId ?? entry.id ?? entry.raw?.id });
  };

  return (
    <SharedMyLedger
      portal="middleman"
      title="My Financial Ledger & Account Statements"
      subtitle="Double-entry financial accounting across Farmer Payables, Vendor & Customer Receivables, and Cash Settlements"
      entries={balancedLedger}
      summaryCards={summaryCards}
      subLedgerTabs={MIDDLEMAN_SUB_LEDGER_TABS}
      ledgerCategories={['Farmer Purchase', 'Vendor Sale', 'Customer Sale']}
      partyCategories={['Farmer', 'Vendor', 'Customer']}
      statusOptions={['Paid', 'Partially Paid', 'Unpaid', 'Pending', 'Overdue']}
      showProcessingExpenses={false}
      canSettleRow={(row) => (Number(row.outstandingAmount) || 0) > 0 && row.status !== 'Paid' && row.status !== 'Cancelled'}
      onQuickSettleRow={handleQuickSettle}
      exportFilePrefix="Middleman_Ledger"
    />
  );
};

export default LedgerPage;
