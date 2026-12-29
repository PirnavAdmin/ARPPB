import { useState, useMemo, useEffect, useCallback } from 'react';
import { useSearchParams } from 'react-router-dom';
import { toast } from 'sonner';
import {
  CreditCard,
  ArrowUpRight,
  ArrowDownLeft,
  ShoppingCart,
  TrendingUp,
  Factory,
  CheckCircle2,
  AlertCircle,
  Award,
} from 'lucide-react';
import { useVendor } from '../../../hooks/useVendor';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';
import { LEDGER_CATEGORIES } from '../../../utils/constants';
import VendorModal from '../VendorModal';
import SharedMyLedger from '../../../components/shared/ledger/MyLedger';

const SUB_LEDGER_TABS = [
  {
    id: 'All',
    label: 'All Journal Entries (Party-Wise Balances)',
  },
  {
    id: 'Payables',
    label: 'Payables Sub-Ledger (Farmers, Middlemen & Service Providers)',
  },
  {
    id: 'Receivables',
    label: 'Customer Receivables Sub-Ledger (Buyers)',
  },
  {
    id: 'Expenses',
    label: 'Processing & Operating Expenses',
  },
];

export default function VendorLedger() {
  const {
    ledger,
    farmers,
    middlemen,
    customers,
    financialSummary,
    recordFinancialSettlement,
  } = useVendor();

  const [searchParams] = useSearchParams();
  const [activeSubLedger, setActiveSubLedger] = useState(() => {
    const t = String(searchParams.get('tab') || '').toLowerCase();
    if (t === 'payables') return 'Payables';
    if (t === 'receivables') return 'Receivables';
    if (t === 'expenses') return 'Expenses';
    return 'All';
  });

  useEffect(() => {
    const t = String(searchParams.get('tab') || '').toLowerCase();
    if (t === 'payables') setActiveSubLedger('Payables');
    else if (t === 'receivables') setActiveSubLedger('Receivables');
    else if (t === 'expenses') setActiveSubLedger('Expenses');
  }, [searchParams]);

  // Settlement Modal State
  const [isSettlementModalOpen, setIsSettlementModalOpen] = useState(false);
  const [isSubmittingSettlement, setIsSubmittingSettlement] = useState(false);
  const [settlementForm, setSettlementForm] = useState({
    settlementType: 'Supplier Payment',
    partyCategory: 'Farmer',
    partyId: '',
    partyName: '',
    referenceTransactionId: '',
    ledgerEntryId: '',
    amount: '',
    paymentMode: 'NEFT / RTGS',
    notes: '',
    date: new Date().toISOString().slice(0, 10),
    originalAmount: 0,
    previouslyPaid: 0,
    remainingBalance: 0,
  });

  // Compute accurate, domain-separated Running Balances chronologically
  const enrichedLedger = useMemo(() => {
    const chronological = [...ledger].sort((a, b) => {
      if (a.date !== b.date) return a.date.localeCompare(b.date);
      return a.id.localeCompare(b.id);
    });

    const partyBalances = {};
    middlemen.forEach((m) => {
      partyBalances[m.id] = Number(m.openingBalance || 0);
    });
    customers.forEach((c) => {
      partyBalances[c.id] = Number(c.openingBalance || 0);
    });

    let payableSubLedgerRunning = middlemen.reduce(
      (s, m) => s + Number(m.openingBalance || 0),
      0
    );
    let receivableSubLedgerRunning = customers.reduce(
      (s, c) => s + Number(c.openingBalance || 0),
      0
    );
    let expenseSubLedgerRunning = 0;

    const computed = chronological.map((entry) => {
      const pId = entry.partyId || entry.partyName;
      const prevPartyBal = partyBalances[pId] || 0;
      const dr = Number(entry.debit || 0);
      const cr = Number(entry.credit || 0);

      let nextPartyBal = prevPartyBal;
      let balanceLabel = 'Party Bal';
      let subLedgerGroup = 'Expenses';

      if (
        entry.partyCategory === 'Farmer' ||
        entry.partyCategory === 'Middleman' ||
        entry.partyCategory === 'Transporter' ||
        entry.partyCategory === 'Service Provider'
      ) {
        nextPartyBal = prevPartyBal + cr - dr;
        payableSubLedgerRunning += cr - dr;
        balanceLabel = 'Payable Due';
        subLedgerGroup = 'Payables';
      } else if (entry.partyCategory === 'Customer') {
        nextPartyBal = prevPartyBal + dr - cr;
        receivableSubLedgerRunning += dr - cr;
        balanceLabel = 'Receivable Due';
        subLedgerGroup = 'Receivables';
      } else {
        nextPartyBal = prevPartyBal + dr;
        expenseSubLedgerRunning += dr;
        balanceLabel = 'Cum. Expense';
        subLedgerGroup = 'Expenses';
      }

      partyBalances[pId] = nextPartyBal;

      return {
        ...entry,
        partyRunningBalance: nextPartyBal,
        payableSubLedgerRunning,
        receivableSubLedgerRunning,
        expenseSubLedgerRunning,
        balanceLabel,
        subLedgerGroup,
      };
    });

    return computed
      .reverse()
      .map((item) => {
        let displayRunningBalance = item.partyRunningBalance;
        let displayLabel = `${(item.partyName || 'Party').split(' ')[0]} ${item.balanceLabel}`;

        if (activeSubLedger === 'Payables') {
          displayRunningBalance = item.payableSubLedgerRunning;
          displayLabel = 'Total Payables Bal';
        } else if (activeSubLedger === 'Receivables') {
          displayRunningBalance = item.receivableSubLedgerRunning;
          displayLabel = 'Total Receivables Bal';
        } else if (activeSubLedger === 'Expenses') {
          displayRunningBalance = item.expenseSubLedgerRunning;
          displayLabel = 'Total Expense Bal';
        }

        return {
          ...item,
          runningBalance: displayRunningBalance,
          balanceLabel: displayLabel,
        };
      });
  }, [ledger, middlemen, customers, activeSubLedger]);

  // 8 Standardized Summary KPI Cards
  const summaryCards = useMemo(() => {
    const grossReceivables =
      customers.reduce((s, c) => s + Number(c.openingBalance || 0), 0) +
      (financialSummary.totalSalesRevenue || 0);

    return [
      {
        title: '1. Total Purchases',
        value: formatCurrency(financialSummary.totalPurchasesAmount || 0),
        subtitle: 'Confirmed farmer & middleman procurement',
        icon: ShoppingCart,
      },
      {
        title: '2. Total Sales',
        value: formatCurrency(financialSummary.totalSalesRevenue || 0),
        subtitle: 'Confirmed finished product invoices',
        icon: TrendingUp,
      },
      {
        title: '3. Processing Expenses',
        value: formatCurrency(financialSummary.totalProcessingExpenses || 0),
        subtitle: 'Labour, machine, electricity & packaging',
        icon: Factory,
      },
      {
        title: '4. Total Payables',
        value: formatCurrency(financialSummary.expectedPayables || 0),
        subtitle: 'Unsettled dues to Farmers & Middlemen',
        icon: ArrowUpRight,
      },
      {
        title: '5. Total Receivables',
        value: formatCurrency(grossReceivables),
        subtitle: 'Gross customer billing + opening dues',
        icon: ArrowDownLeft,
      },
      {
        title: '6. Amount Received',
        value: formatCurrency(financialSummary.customerReceiptsTotal || 0),
        subtitle: 'Realized collections from customers',
        icon: CheckCircle2,
      },
      {
        title: '7. Outstanding Amount',
        value: formatCurrency(financialSummary.expectedReceivables || 0),
        subtitle: 'Net pending customer receivables',
        icon: AlertCircle,
      },
      {
        title: '8. Estimated Profit',
        value: formatCurrency(financialSummary.estimatedProfit || 0),
        subtitle: 'Sales − Allocated Raw Mat − Processing Exp',
        icon: Award,
      },
    ];
  }, [financialSummary, customers]);

  const handleOpenQuickSettle = (entry) => {
    const isSupplier =
      entry.partyCategory === 'Farmer' || entry.partyCategory === 'Middleman';
    const debit = Number(entry.debit || 0);
    const credit = Number(entry.credit || 0);
    const originalAmount = Math.max(debit, credit);
    const previouslyPaid = Number(entry.settledAmount ?? entry.paidAmount ?? 0);
    const remainingBalance = Number(
      entry.outstandingAmount !== undefined &&
        entry.outstandingAmount !== null &&
        entry.outstandingAmount > 0
        ? entry.outstandingAmount
        : Math.max(0, originalAmount - previouslyPaid)
    );

    setSettlementForm({
      settlementType: isSupplier ? 'Supplier Payment' : 'Customer Payment',
      partyCategory: entry.partyCategory,
      partyId: entry.partyId || entry.partyCode,
      partyName: entry.partyName,
      referenceTransactionId: entry.transactionId || entry.id,
      ledgerEntryId: entry.id,
      amount: String(remainingBalance > 0 ? remainingBalance : ''),
      paymentMode: 'NEFT / RTGS',
      notes: `Settlement against ${entry.transactionId || entry.id}`,
      date: new Date().toISOString().slice(0, 10),
      originalAmount,
      previouslyPaid,
      remainingBalance,
    });
    setIsSettlementModalOpen(true);
  };

  const getPartyOutstandingMetrics = useCallback(
    (category, partyId) => {
      if (!partyId) {
        return { originalAmount: 0, previouslyPaid: 0, remainingBalance: 0, firstOpenEntry: null };
      }
      const openEntries = ledger.filter((l) => {
        const cat = String(l.category || '').toLowerCase();
        if (cat.includes('payment') || cat.includes('receipt')) return false;
        const st = String(l.status || '').toLowerCase();
        if (st === 'paid' || st === 'cancelled') return false;
        if (String(l.partyCategory || '').toLowerCase() !== String(category || '').toLowerCase()) {
          return false;
        }
        return String(l.partyId || l.partyCode || '') === String(partyId);
      });

      if (openEntries.length > 0) {
        const originalAmount = openEntries.reduce(
          (s, e) => s + Math.max(Number(e.debit || 0), Number(e.credit || 0)),
          0
        );
        const previouslyPaid = openEntries.reduce(
          (s, e) => s + Number(e.settledAmount ?? e.paidAmount ?? 0),
          0
        );
        const remainingBalance = openEntries.reduce((s, e) => {
          const total = Math.max(Number(e.debit || 0), Number(e.credit || 0));
          const paid = Number(e.settledAmount ?? e.paidAmount ?? 0);
          const out =
            e.outstandingAmount !== undefined && e.outstandingAmount !== null
              ? Number(e.outstandingAmount)
              : Math.max(0, total - paid);
          return s + Math.max(0, out);
        }, 0);
        return {
          originalAmount,
          previouslyPaid,
          remainingBalance,
          firstOpenEntry: openEntries[0],
        };
      }

      const partnerList =
        category === 'Farmer' ? farmers : category === 'Middleman' ? middlemen : customers;
      const partner = partnerList.find((p) => p.id === partyId);
      const due =
        category === 'Customer'
          ? Number(partner?.pendingReceivable || 0)
          : Number(partner?.pendingPayable || 0);
      return {
        originalAmount: due,
        previouslyPaid: 0,
        remainingBalance: due,
        firstOpenEntry: null,
      };
    },
    [ledger, farmers, middlemen, customers]
  );

  // Open ledger invoices/purchases for the currently selected party in the settlement modal
  const partyOpenInvoices = useMemo(() => {
    if (!settlementForm.partyId) return [];
    return ledger.filter((l) => {
      const cat = String(l.category || '').toLowerCase();
      if (cat.includes('payment') || cat.includes('receipt')) return false;
      const st = String(l.status || '').toLowerCase();
      if (st === 'paid' || st === 'cancelled') return false;
      if (
        String(l.partyCategory || '').toLowerCase() !==
        String(settlementForm.partyCategory || '').toLowerCase()
      ) {
        return false;
      }
      return String(l.partyId || l.partyCode || '') === String(settlementForm.partyId);
    });
  }, [ledger, settlementForm.partyId, settlementForm.partyCategory]);

  // Previous payment installments for the selected reference transaction
  const previousInstallments = useMemo(() => {
    const refTx = String(settlementForm.referenceTransactionId || '').trim();
    const ldgId = String(settlementForm.ledgerEntryId || '').trim();
    if (!refTx && !ldgId) return [];
    return ledger.filter((l) => {
      const cat = String(l.category || '').toLowerCase();
      if (!cat.includes('payment') && !cat.includes('receipt')) return false;
      if (refTx && (l.transactionId === refTx || l.referenceNo === refTx || l.description?.includes(refTx))) {
        return true;
      }
      if (ldgId && l.relatedEntryId && String(l.relatedEntryId) === String(ldgId)) {
        return true;
      }
      return false;
    });
  }, [ledger, settlementForm.referenceTransactionId, settlementForm.ledgerEntryId]);

  const handleOpenNewSettlementModal = (type = 'Supplier Payment') => {
    const today = new Date().toISOString().slice(0, 10);
    if (type === 'Supplier Payment') {
      const fWithDue = farmers.find((x) => Number(x.pendingPayable || 0) > 0) || farmers[0];
      const metrics = getPartyOutstandingMetrics('Farmer', fWithDue?.id);
      setSettlementForm({
        settlementType: 'Supplier Payment',
        partyCategory: 'Farmer',
        partyId: fWithDue?.id || '',
        partyName: fWithDue?.farmerName || '',
        referenceTransactionId: '',
        ledgerEntryId: '',
        amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
        paymentMode: 'NEFT / RTGS',
        notes: 'Part settlement of raw material procurement dues',
        date: today,
        originalAmount: metrics.originalAmount,
        previouslyPaid: metrics.previouslyPaid,
        remainingBalance: metrics.remainingBalance,
      });
    } else {
      const cWithDue = customers.find((x) => Number(x.pendingReceivable || 0) > 0) || customers[0];
      const metrics = getPartyOutstandingMetrics('Customer', cWithDue?.id);
      setSettlementForm({
        settlementType: 'Customer Payment',
        partyCategory: 'Customer',
        partyId: cWithDue?.id || '',
        partyName: cWithDue?.customerName || '',
        referenceTransactionId: '',
        ledgerEntryId: '',
        amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
        paymentMode: 'NEFT / RTGS',
        notes: 'Customer invoice collection receipt',
        date: today,
        originalAmount: metrics.originalAmount,
        previouslyPaid: metrics.previouslyPaid,
        remainingBalance: metrics.remainingBalance,
      });
    }
    setIsSettlementModalOpen(true);
  };

  const handleSubmitSettlement = async (e) => {
    e.preventDefault();
    const numAmount = Number(settlementForm.amount) || 0;
    if (numAmount <= 0) {
      toast.error('Payment amount must be greater than 0.');
      return;
    }
    if (
      settlementForm.remainingBalance > 0 &&
      numAmount > settlementForm.remainingBalance
    ) {
      toast.error(
        `Payment amount (₹${numAmount.toLocaleString('en-IN')}) cannot exceed remaining balance of ₹${settlementForm.remainingBalance.toLocaleString('en-IN')}`
      );
      return;
    }

    setIsSubmittingSettlement(true);
    try {
      const res = await recordFinancialSettlement(settlementForm);
      if (res?.success) {
        setIsSettlementModalOpen(false);
      }
    } finally {
      setIsSubmittingSettlement(false);
    }
  };

  // Party options for settlement modal
  const settlementParties = useMemo(() => {
    if (settlementForm.partyCategory === 'Farmer') {
      return farmers.map((f) => ({ id: f.id, name: f.farmerName }));
    }
    if (settlementForm.partyCategory === 'Middleman') {
      return middlemen.map((m) => ({ id: m.id, name: m.businessName }));
    }
    return customers.map((c) => ({ id: c.id, name: c.customerName }));
  }, [settlementForm.partyCategory, farmers, middlemen, customers]);

  const canSettleVendorRow = (row) => {
    if (!row) return false;
    const debit = Number(row.debit || 0);
    const credit = Number(row.credit || 0);
    const total = debit > 0 ? debit : credit;
    const settled = Number(row.settledAmount ?? row.paidAmount ?? 0);
    const outstanding = Number(
      row.outstandingAmount !== undefined && row.outstandingAmount !== null
        ? row.outstandingAmount
        : Math.max(0, total - settled)
    );
    if (outstanding <= 0) return false;

    const statusNorm = String(row.status || '').trim().toLowerCase();
    if (
      statusNorm === 'paid' ||
      statusNorm === 'fully paid' ||
      statusNorm === 'settled' ||
      statusNorm === 'cancelled'
    ) {
      return false;
    }

    const cat = String(row.category || '').toLowerCase();
    const pCat = String(row.partyCategory || '').toLowerCase();

    // Settleable entries: purchases, service expenses, and sales (not receipt/payment settlement records)
    const isSettleableCategory =
      cat.includes('purchase') ||
      cat.includes('service expense') ||
      cat.includes('logistics') ||
      cat.includes('sale') ||
      pCat === 'farmer' ||
      pCat === 'middleman' ||
      pCat === 'transporter' ||
      pCat === 'service provider' ||
      pCat === 'customer' ||
      cat === 'purchase' ||
      cat === 'sale';

    const isNonPaymentCategory = !cat.includes('payment') && !cat.includes('receipt');

    return isSettleableCategory && isNonPaymentCategory;
  };

  return (
    <SharedMyLedger
      portal="vendor"
      title="My Financial Ledger & Account Statements"
      subtitle="Double-entry financial accounting across Supplier & Service-Provider Payables, Customer Receivables, Processing Expenses, and Settlements"
      entries={enrichedLedger}
      summaryCards={summaryCards}
      subLedgerTabs={SUB_LEDGER_TABS}
      activeSubLedger={activeSubLedger}
      onSubLedgerChange={setActiveSubLedger}
      ledgerCategories={[...LEDGER_CATEGORIES, 'Service Expense']}
      partyCategories={['Farmer', 'Middleman', 'Transporter', 'Service Provider', 'Customer', 'Processing Plant']}
      statusOptions={['Paid', 'Partially Paid', 'Unpaid']}
      showProcessingExpenses={true}
      canSettleRow={canSettleVendorRow}
      onQuickSettleRow={handleOpenQuickSettle}
      exportFilePrefix="Vendor_Ledger"
      headerSettlementActions={
        <>
          <button
            type="button"
            onClick={() => handleOpenNewSettlementModal('Supplier Payment')}
            className="inline-flex items-center gap-1.5 px-3 py-2 text-xs font-bold rounded-lg border border-brand-primary text-brand-primary hover:bg-brand-light/50 transition-colors cursor-pointer"
          >
            <ArrowUpRight className="w-4 h-4" />
            Pay Supplier
          </button>
          <button
            type="button"
            onClick={() => handleOpenNewSettlementModal('Customer Payment')}
            className="inline-flex items-center gap-1.5 px-3 py-2 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
          >
            <ArrowDownLeft className="w-4 h-4" />
            Record Customer Receipt
          </button>
        </>
      }
      customSettlementModal={
        <VendorModal
          isOpen={isSettlementModalOpen}
          onClose={() => setIsSettlementModalOpen(false)}
          title={`Record Financial Settlement – ${settlementForm.settlementType}`}
          subtitle="Post supplier payment or customer receipt directly to the Vendor Ledger"
          size="md"
        >
          <form onSubmit={handleSubmitSettlement} className="space-y-4 text-xs">
            {/* Financial Overview Cards when linked transaction or balance exists */}
            {settlementForm.originalAmount > 0 && (
              <div className="grid grid-cols-3 gap-2.5">
                <div className="p-2.5 rounded-xl bg-brand-background border border-brand-border">
                  <span className="text-[10px] text-brand-muted block">Original Amount</span>
                  <span className="text-xs font-bold text-brand-text">
                    {formatCurrency(settlementForm.originalAmount)}
                  </span>
                </div>
                <div className="p-2.5 rounded-xl bg-brand-success-light/30 border border-brand-success/20">
                  <span className="text-[10px] text-brand-success block">Already Paid</span>
                  <span className="text-xs font-bold text-brand-success">
                    {formatCurrency(settlementForm.previouslyPaid)}
                  </span>
                </div>
                <div className="p-2.5 rounded-xl bg-brand-error-light/20 border border-brand-error/20">
                  <span className="text-[10px] text-brand-error block">Remaining Balance</span>
                  <span className="text-xs font-bold text-brand-error">
                    {formatCurrency(settlementForm.remainingBalance)}
                  </span>
                </div>
              </div>
            )}

            <div className="grid grid-cols-2 gap-3">
              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Settlement Type
                </label>
                <select
                  value={settlementForm.settlementType}
                  onChange={(e) => {
                    const isSup = e.target.value === 'Supplier Payment';
                    const nextCat = isSup ? 'Farmer' : 'Customer';
                    const defaultParty = isSup
                      ? farmers.find((x) => Number(x.pendingPayable || 0) > 0) || farmers[0]
                      : customers.find((x) => Number(x.pendingReceivable || 0) > 0) || customers[0];
                    const metrics = getPartyOutstandingMetrics(nextCat, defaultParty?.id);
                    setSettlementForm((p) => ({
                      ...p,
                      settlementType: e.target.value,
                      partyCategory: nextCat,
                      partyId: defaultParty?.id || '',
                      partyName: isSup
                        ? defaultParty?.farmerName || ''
                        : defaultParty?.customerName || '',
                      referenceTransactionId: '',
                      ledgerEntryId: '',
                      amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
                      originalAmount: metrics.originalAmount,
                      previouslyPaid: metrics.previouslyPaid,
                      remainingBalance: metrics.remainingBalance,
                    }));
                  }}
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                >
                  <option value="Supplier Payment">
                    Supplier Payment (Debit Payable)
                  </option>
                  <option value="Customer Payment">
                    Customer Receipt (Credit Receivable)
                  </option>
                </select>
              </div>

              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Party Category
                </label>
                <select
                  value={settlementForm.partyCategory}
                  onChange={(e) => {
                    const cat = e.target.value;
                    const first =
                      cat === 'Farmer'
                        ? farmers.find((x) => Number(x.pendingPayable || 0) > 0) || farmers[0]
                        : cat === 'Middleman'
                        ? middlemen.find((x) => Number(x.pendingPayable || 0) > 0) || middlemen[0]
                        : customers.find((x) => Number(x.pendingReceivable || 0) > 0) || customers[0];
                    const metrics = getPartyOutstandingMetrics(cat, first?.id);
                    setSettlementForm((p) => ({
                      ...p,
                      partyCategory: cat,
                      settlementType:
                        cat === 'Customer'
                          ? 'Customer Payment'
                          : 'Supplier Payment',
                      partyId: first?.id || '',
                      partyName:
                        cat === 'Farmer'
                          ? first?.farmerName || ''
                          : cat === 'Middleman'
                          ? first?.businessName || ''
                          : first?.customerName || '',
                      referenceTransactionId: '',
                      ledgerEntryId: '',
                      amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
                      originalAmount: metrics.originalAmount,
                      previouslyPaid: metrics.previouslyPaid,
                      remainingBalance: metrics.remainingBalance,
                    }));
                  }}
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                >
                  <option value="Farmer">Farmer</option>
                  <option value="Middleman">Middleman</option>
                  <option value="Customer">Customer</option>
                </select>
              </div>
            </div>

            <div className="grid grid-cols-2 gap-3">
              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Select Party <span className="text-brand-error">*</span>
                </label>
                <select
                  value={settlementForm.partyId}
                  onChange={(e) => {
                    const found = settlementParties.find(
                      (x) => x.id === e.target.value
                    );
                    const metrics = getPartyOutstandingMetrics(
                      settlementForm.partyCategory,
                      e.target.value
                    );
                    setSettlementForm((p) => ({
                      ...p,
                      partyId: e.target.value,
                      partyName: found?.name || '',
                      referenceTransactionId: '',
                      ledgerEntryId: '',
                      amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
                      originalAmount: metrics.originalAmount,
                      previouslyPaid: metrics.previouslyPaid,
                      remainingBalance: metrics.remainingBalance,
                    }));
                  }}
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                >
                  {settlementParties.map((pt) => (
                    <option key={pt.id} value={pt.id}>
                      {pt.name} ({pt.id})
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Linked Invoice / Purchase (Optional)
                </label>
                <select
                  value={settlementForm.ledgerEntryId || ''}
                  onChange={(e) => {
                    const chosenId = e.target.value;
                    if (!chosenId) {
                      const metrics = getPartyOutstandingMetrics(
                        settlementForm.partyCategory,
                        settlementForm.partyId
                      );
                      setSettlementForm((p) => ({
                        ...p,
                        ledgerEntryId: '',
                        referenceTransactionId: '',
                        amount: metrics.remainingBalance > 0 ? String(metrics.remainingBalance) : '',
                        originalAmount: metrics.originalAmount,
                        previouslyPaid: metrics.previouslyPaid,
                        remainingBalance: metrics.remainingBalance,
                      }));
                      return;
                    }
                    const entry = partyOpenInvoices.find((inv) => inv.id === chosenId);
                    if (entry) {
                      const orig = Math.max(Number(entry.debit || 0), Number(entry.credit || 0));
                      const paid = Number(entry.settledAmount ?? entry.paidAmount ?? 0);
                      const rem =
                        entry.outstandingAmount !== undefined && entry.outstandingAmount !== null
                          ? Number(entry.outstandingAmount)
                          : Math.max(0, orig - paid);
                      setSettlementForm((p) => ({
                        ...p,
                        ledgerEntryId: entry.id,
                        referenceTransactionId: entry.transactionId || entry.id,
                        amount: rem > 0 ? String(rem) : '',
                        originalAmount: orig,
                        previouslyPaid: paid,
                        remainingBalance: rem,
                        notes: `Settlement against ${entry.transactionId || entry.id}`,
                      }));
                    }
                  }}
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                >
                  <option value="">General Account Settlement (Oldest Open Dues)</option>
                  {partyOpenInvoices.map((inv) => {
                    const orig = Math.max(Number(inv.debit || 0), Number(inv.credit || 0));
                    const paid = Number(inv.settledAmount ?? inv.paidAmount ?? 0);
                    const rem =
                      inv.outstandingAmount !== undefined && inv.outstandingAmount !== null
                        ? Number(inv.outstandingAmount)
                        : Math.max(0, orig - paid);
                    return (
                      <option key={inv.id} value={inv.id}>
                        {inv.transactionId || inv.id} — Due: {formatCurrency(rem)} ({inv.status})
                      </option>
                    );
                  })}
                </select>
              </div>
            </div>

            {previousInstallments.length > 0 && (
              <div className="p-2.5 rounded-xl border border-brand-border bg-brand-background/70 space-y-1.5">
                <p className="text-[11px] font-bold text-brand-text">
                  Previous Payment Installments ({previousInstallments.length})
                </p>
                <div className="max-h-24 overflow-y-auto divide-y divide-brand-border/60">
                  {previousInstallments.map((inst) => {
                    const amt = Math.max(Number(inst.debit || 0), Number(inst.credit || 0));
                    return (
                      <div key={inst.id} className="py-1 flex items-center justify-between text-[11px]">
                        <span className="text-brand-muted">
                          {formatDate(inst.date)} • {inst.paymentMode || 'NEFT / RTGS'} ({inst.id})
                        </span>
                        <span className="font-bold text-brand-success">{formatCurrency(amt)}</span>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}

            <div className="grid grid-cols-3 gap-3">
              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Amount (₹) <span className="text-brand-error">*</span>
                </label>
                <input
                  type="number"
                  min="1"
                  max={settlementForm.remainingBalance > 0 ? settlementForm.remainingBalance : undefined}
                  step="0.01"
                  required
                  value={settlementForm.amount}
                  onChange={(e) =>
                    setSettlementForm((p) => ({ ...p, amount: e.target.value }))
                  }
                  className={`w-full px-3 py-2 rounded-lg border bg-brand-surface text-brand-text font-bold ${
                    settlementForm.remainingBalance > 0 &&
                    Number(settlementForm.amount) > settlementForm.remainingBalance
                      ? 'border-brand-error ring-1 ring-brand-error'
                      : 'border-brand-border'
                  }`}
                />
              </div>

              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Payment Mode
                </label>
                <select
                  value={settlementForm.paymentMode}
                  onChange={(e) =>
                    setSettlementForm((p) => ({
                      ...p,
                      paymentMode: e.target.value,
                    }))
                  }
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                >
                  <option value="NEFT / RTGS">NEFT / RTGS</option>
                  <option value="UPI / IMPS">UPI / IMPS</option>
                  <option value="Cheque / DD">Cheque / DD</option>
                  <option value="Cash">Cash</option>
                </select>
              </div>

              <div>
                <label className="block font-bold text-brand-text mb-1">
                  Settlement Date
                </label>
                <input
                  type="date"
                  value={settlementForm.date}
                  onChange={(e) =>
                    setSettlementForm((p) => ({ ...p, date: e.target.value }))
                  }
                  className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                />
              </div>
            </div>

            {/* Dynamic Live Calculation Card */}
            {settlementForm.remainingBalance > 0 && (
              <div className="p-3 rounded-xl border border-brand-primary/30 bg-brand-light/30 space-y-1.5">
                <div className="flex justify-between items-center text-xs">
                  <span className="text-brand-muted">Payment Amount:</span>
                  <span className="font-bold text-brand-primary">
                    {formatCurrency(Number(settlementForm.amount) || 0)}
                  </span>
                </div>
                <div className="flex justify-between items-center text-xs pt-1 border-t border-brand-primary/20">
                  <span className="font-semibold text-brand-text">
                    Updated Remaining Balance:
                  </span>
                  <span
                    className={`font-extrabold ${
                      Math.max(
                        0,
                        settlementForm.remainingBalance -
                          (Number(settlementForm.amount) || 0)
                      ) === 0
                        ? 'text-brand-success'
                        : 'text-brand-error'
                    }`}
                  >
                    {formatCurrency(
                      Math.max(
                        0,
                        settlementForm.remainingBalance -
                          (Number(settlementForm.amount) || 0)
                      )
                    )}
                  </span>
                </div>
                <div>
                  {Number(settlementForm.amount) >
                  settlementForm.remainingBalance ? (
                    <span className="text-[11px] font-bold text-brand-error block">
                      ⚠️ Overpayment error: Amount exceeds remaining balance of{' '}
                      {formatCurrency(settlementForm.remainingBalance)}.
                    </span>
                  ) : Number(settlementForm.amount) >=
                      settlementForm.remainingBalance &&
                    Number(settlementForm.amount) > 0 ? (
                    <span className="text-[11px] font-semibold text-brand-success block">
                      ✓ Full settlement: Entry status will become "Paid".
                    </span>
                  ) : Number(settlementForm.amount) > 0 ? (
                    <span className="text-[11px] font-semibold text-brand-warning block">
                      ℹ Partial payment: Entry status will become "Partially Paid".
                    </span>
                  ) : null}
                </div>
              </div>
            )}

            <div>
              <label className="block font-bold text-brand-text mb-1">
                Bank UTR / Voucher Narration
              </label>
              <input
                type="text"
                value={settlementForm.notes}
                onChange={(e) =>
                  setSettlementForm((p) => ({ ...p, notes: e.target.value }))
                }
                placeholder="Enter UTR reference or narration..."
                className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
              />
            </div>

            <div className="flex justify-end gap-2 pt-3 border-t border-brand-border">
              <button
                type="button"
                onClick={() => setIsSettlementModalOpen(false)}
                className="px-4 py-2 rounded-lg border border-brand-border text-brand-text font-semibold cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="submit"
                disabled={
                  isSubmittingSettlement ||
                  Number(settlementForm.amount) <= 0 ||
                  (settlementForm.remainingBalance > 0 &&
                    Number(settlementForm.amount) >
                      settlementForm.remainingBalance)
                }
                className={`inline-flex items-center gap-1.5 px-4 py-2 rounded-lg font-bold text-white transition-colors cursor-pointer ${
                  isSubmittingSettlement ||
                  Number(settlementForm.amount) <= 0 ||
                  (settlementForm.remainingBalance > 0 &&
                    Number(settlementForm.amount) >
                      settlementForm.remainingBalance)
                    ? 'bg-brand-muted opacity-50 cursor-not-allowed'
                    : 'bg-brand-primary hover:bg-brand-secondary'
                }`}
              >
                <CreditCard className="w-4 h-4" />
                {isSubmittingSettlement ? 'Posting Voucher...' : 'Post Voucher to Ledger'}
              </button>
            </div>
          </form>
        </VendorModal>
      }
    />
  );
}
