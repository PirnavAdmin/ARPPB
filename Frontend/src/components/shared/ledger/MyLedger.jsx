import { useState, useMemo, useEffect } from 'react';
import { createPortal } from 'react-dom';
import { Link } from 'react-router-dom';
import {
  ShoppingCart,
  TrendingUp,
  Factory,
  ArrowUpRight,
  ArrowDownLeft,
  CheckCircle2,
  AlertCircle,
  Award,
  Calendar,
  Eye,
  CreditCard,
  BookOpen,
  Printer,
  UserCheck,
  Scale,
  Receipt,
  Home,
  ChevronRight,
  Trash2,
  X,
} from 'lucide-react';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import { exportToCSV, printDocumentSummary } from '../../../utils/exportUtils';
import VendorStatCard from '../../../pages/vendor/VendorStatCard';
import VendorSearch from '../../../pages/vendor/VendorSearch';
import VendorFilters from '../../../pages/vendor/VendorFilters';
import VendorDataTable from '../../../pages/vendor/VendorDataTable';
import VendorPagination from '../../../pages/vendor/VendorPagination';
import VendorModal from '../../../pages/vendor/VendorModal';
import VendorStatusBadge from '../../../pages/vendor/VendorStatusBadge';

function MiddlemanLedgerModal({
  isOpen,
  onClose,
  title,
  subtitle = '',
  size = 'lg',
  children,
  footer = null,
}) {
  useEffect(() => {
    if (!isOpen) return undefined;

    const htmlEl = document.documentElement;
    const bodyEl = document.body;
    const scrollX = window.scrollX || window.pageXOffset || htmlEl.scrollLeft || 0;
    const scrollY = window.scrollY || window.pageYOffset || htmlEl.scrollTop || 0;
    const scrollbarWidth = Math.max(0, window.innerWidth - htmlEl.clientWidth);

    const prevHtmlOverflow = htmlEl.style.overflow;
    const prevHtmlOverflowY = htmlEl.style.overflowY;
    const prevHtmlPaddingRight = htmlEl.style.paddingRight;

    htmlEl.style.overflow = 'hidden';
    htmlEl.style.overflowY = 'hidden';

    if (scrollbarWidth > 0) {
      const computedHtmlPaddingRight = parseFloat(window.getComputedStyle(htmlEl).paddingRight) || 0;
      htmlEl.style.paddingRight = `${computedHtmlPaddingRight + scrollbarWidth}px`;
    }

    window.scrollTo(scrollX, scrollY);

    const handleKeyDown = (e) => {
      if (e.key === 'Escape') {
        onClose?.();
      }
    };
    window.addEventListener('keydown', handleKeyDown);

    return () => {
      window.removeEventListener('keydown', handleKeyDown);

      htmlEl.style.overflow = prevHtmlOverflow;
      htmlEl.style.overflowY = prevHtmlOverflowY;
      htmlEl.style.paddingRight = prevHtmlPaddingRight;

      window.scrollTo(scrollX, scrollY);
    };
  }, [isOpen, onClose]);

  if (!isOpen) return null;

  const sizeClass =
    size === 'sm'
      ? 'max-w-md'
      : size === 'md'
      ? 'max-w-xl'
      : size === 'xl'
      ? 'max-w-5xl'
      : 'max-w-3xl';

  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="middleman-ledger-modal-title"
      className="fixed inset-0 z-50 flex items-center justify-center p-4 sm:p-6 bg-brand-text/50 backdrop-blur-xs overscroll-contain"
    >
      <div
        className={`relative w-full ${sizeClass} max-h-[min(85vh,calc(100vh-2rem))] bg-brand-surface rounded-xl border border-brand-border shadow-xl overflow-hidden flex flex-col`}
      >
        <div className="flex items-start justify-between gap-4 px-5 py-3.5 bg-brand-light/40 border-b border-brand-border shrink-0">
          <div>
            <h2 id="middleman-ledger-modal-title" className="text-base font-bold text-brand-primary">
              {title}
            </h2>
            {subtitle && <p className="text-xs text-brand-muted mt-0.5">{subtitle}</p>}
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close modal"
            className="p-1.5 rounded-lg text-brand-muted hover:text-brand-primary hover:bg-brand-light transition-colors cursor-pointer shrink-0"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        <div className="p-5 flex-1 min-h-0 overflow-y-auto overflow-x-hidden overscroll-contain">
          {children}
        </div>

        {footer && (
          <div className="px-5 py-3 bg-brand-background border-t border-brand-border flex items-center justify-end gap-2.5 shrink-0">
            {footer}
          </div>
        )}
      </div>
    </div>,
    document.body
  );
}
import VendorExportMenu from '../../../pages/vendor/VendorExportMenu';

const ICON_MAP = {
  ShoppingCart,
  TrendingUp,
  Factory,
  ArrowUpRight,
  ArrowDownLeft,
  CheckCircle2,
  AlertCircle,
  Award,
};

/**
 * Shared, standardized My Ledger screen component used by both
 * Vendor Portal and Middleman Portal while keeping portal data isolated.
 */
export default function MyLedger({
  portal = 'vendor',
  title = 'My Financial Ledger & Account Statements',
  subtitle = 'Double-entry financial accounting across Supplier Payables, Buyer Receivables, Expenses, and Settlements',
  entries = [],
  summaryCards = [],
  subLedgerTabs = [
    { id: 'All', label: 'All Journal Entries (Party-Wise Balances)' },
    { id: 'Payables', label: 'Supplier Payables Sub-Ledger' },
    { id: 'Receivables', label: 'Customer Receivables Sub-Ledger' },
    { id: 'Expenses', label: 'Processing & Operating Expenses' },
  ],
  activeSubLedger: controlledSubLedger,
  onSubLedgerChange,
  ledgerCategories = [],
  partyCategories = ['Farmer', 'Middleman', 'Customer', 'Processing Plant'],
  statusOptions = ['Paid', 'Partial', 'Partially Paid', 'Unpaid', 'Pending', 'Overdue'],
  showProcessingExpenses = true,
  canSettleRow,
  onQuickSettleRow,
  canDeleteRow,
  onDeleteRow,
  headerSettlementActions = null,
  customSettlementModal = null,
  exportFilePrefix = 'Financial_Ledger',
}) {
  const [internalSubLedger, setInternalSubLedger] = useState('All');
  const activeSubLedger =
    controlledSubLedger !== undefined ? controlledSubLedger : internalSubLedger;

  const handleSubLedgerSelect = (tabId) => {
    if (onSubLedgerChange) {
      onSubLedgerChange(tabId);
    } else {
      setInternalSubLedger(tabId);
    }
  };

  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);

  const [filters, setFilters] = useState({
    datePreset: 'All Time',
    category: 'All',
    partyCategory: 'All',
    partyName: 'All',
    entrySide: 'All',
    status: 'All',
  });

  const [selectedVoucherId, setSelectedVoucherId] = useState(null);

  // Built-in Quick Settle Modal State (used when customSettlementModal is not supplied)
  const [settlingEntry, setSettlingEntry] = useState(null);
  const [settleAmount, setSettleAmount] = useState('');
  const [settleMode, setSettleMode] = useState('NEFT / RTGS');
  const [settleNotes, setSettleNotes] = useState('');
  const [settleRef, setSettleRef] = useState('');
  const [isSubmittingSettle, setIsSubmittingSettle] = useState(false);
  const [settleError, setSettleError] = useState(null);

  // Normalize entries without mutating source objects
  const normalizedEntries = useMemo(() => {
    return (entries || []).map((item, idx) => {
      const id = item.id || item.ledgerId || `LDG-${idx + 1}`;
      const partyCategory = item.partyCategory || 'Farmer';
      const category =
        item.category ||
        (partyCategory === 'Farmer'
          ? 'Farmer Purchase'
          : partyCategory === 'Vendor'
          ? 'Vendor Sale'
          : partyCategory === 'Customer'
          ? 'Customer Sale'
          : 'Ledger Entry');

      const subLedgerGroup =
        item.subLedgerGroup ||
        (partyCategory === 'Farmer' || partyCategory === 'Middleman'
          ? 'Payables'
          : partyCategory === 'Customer' || partyCategory === 'Vendor'
          ? 'Receivables'
          : 'Expenses');

      const runningBalance = Number(item.runningBalance || 0);
      const balanceLabel =
        item.balanceLabel ||
        (subLedgerGroup === 'Payables'
          ? 'Payable Due'
          : subLedgerGroup === 'Receivables'
          ? 'Receivable Due'
          : 'Running Bal');

      const debit = Number(item.debit || 0);
      const credit = Number(item.credit || 0);
      const totalAmount = debit > 0 ? debit : credit;
      const settledAmount = Number(item.settledAmount ?? item.paidAmount ?? 0);
      const outstandingAmount = Number(
        item.outstandingAmount !== undefined && item.outstandingAmount !== null
          ? item.outstandingAmount
          : totalAmount > 0
          ? Math.max(0, totalAmount - settledAmount)
          : 0
      );

      let status = item.status || 'Pending';
      if (status === 'Partial') status = 'Partially Paid';
      if (totalAmount > 0) {
        if (outstandingAmount <= 0) {
          status = 'Paid';
        } else if (settledAmount > 0) {
          status = 'Partially Paid';
        }
      }

      return {
        raw: item,
        id,
        date: item.date || '—',
        transactionId: item.transactionId || item.transactionCode || '—',
        category,
        description: item.description || item.narration || '—',
        partyId: item.partyId || item.partyCode || '—',
        partyName: item.partyName || '—',
        partyCategory,
        debit,
        credit,
        processingExpenses: Number(item.processingExpenses || 0),
        settledAmount,
        outstandingAmount,
        paymentMode: item.paymentMode || item.paymentMethod || 'NEFT / RTGS',
        referenceNo: item.referenceNo || item.referenceTransactionId || item.transactionId || '—',
        relatedEntryId: item.relatedEntryId || null,
        runningBalance,
        balanceLabel,
        subLedgerGroup,
        expectedPaymentDate: item.expectedPaymentDate || item.dueDate || '—',
        status,
      };
    });
  }, [entries]);

  const uniqueParties = useMemo(() => {
    const names = Array.from(
      new Set(normalizedEntries.map((l) => l.partyName).filter(Boolean))
    );
    return names.sort();
  }, [normalizedEntries]);

  const availableLedgerCategories = useMemo(() => {
    if (ledgerCategories && ledgerCategories.length > 0) return ledgerCategories;
    return Array.from(
      new Set(normalizedEntries.map((l) => l.category).filter(Boolean))
    );
  }, [ledgerCategories, normalizedEntries]);

  // Filtered Entries
  const filteredEntries = useMemo(() => {
    return normalizedEntries.filter((entry) => {
      if (
        activeSubLedger !== 'All' &&
        entry.subLedgerGroup !== activeSubLedger
      ) {
        return false;
      }

      if (debouncedSearch) {
        const q = debouncedSearch.toLowerCase();
        const match = [
          entry.id,
          entry.transactionId,
          entry.description,
          entry.partyName,
          entry.partyId,
          entry.category,
        ]
          .filter(Boolean)
          .some((v) => String(v).toLowerCase().includes(q));
        if (!match) return false;
      }

      if (
        filters.datePreset !== 'All Time' &&
        !isDateInRange(entry.date, filters.datePreset, '', '', new Date().toISOString().slice(0, 10))
      ) {
        return false;
      }

      if (filters.category !== 'All' && entry.category !== filters.category) {
        return false;
      }

      if (
        filters.partyCategory !== 'All' &&
        entry.partyCategory !== filters.partyCategory
      ) {
        return false;
      }

      if (filters.partyName !== 'All' && entry.partyName !== filters.partyName) {
        return false;
      }

      if (filters.entrySide === 'Debit' && !(entry.debit > 0)) {
        return false;
      }
      if (filters.entrySide === 'Credit' && !(entry.credit > 0)) {
        return false;
      }

      if (filters.status !== 'All' && entry.status !== filters.status) {
        return false;
      }

      return true;
    });
  }, [normalizedEntries, activeSubLedger, debouncedSearch, filters]);

  const pagination = usePagination(filteredEntries, 10);

  // Date-wise totals for currently filtered entries
  const dateWiseTotals = useMemo(() => {
    const map = {};
    filteredEntries.forEach((e) => {
      if (!map[e.date]) {
        map[e.date] = {
          date: e.date,
          count: 0,
          totalDebit: 0,
          totalCredit: 0,
          totalProcExp: 0,
        };
      }
      map[e.date].count += 1;
      map[e.date].totalDebit += Number(e.debit || 0);
      map[e.date].totalCredit += Number(e.credit || 0);
      map[e.date].totalProcExp += Number(e.processingExpenses || 0);
    });
    return Object.values(map)
      .sort((a, b) => b.date.localeCompare(a.date))
      .slice(0, 6);
  }, [filteredEntries]);

  const selectedVoucher = useMemo(
    () => normalizedEntries.find((e) => e.id === selectedVoucherId) || null,
    [normalizedEntries, selectedVoucherId]
  );

  const selectedVoucherFinancials = useMemo(() => {
    if (!selectedVoucher) return null;

    const isPaymentVoucher =
      selectedVoucher.category?.toLowerCase().includes('payment') ||
      selectedVoucher.category?.toLowerCase().includes('receipt');

    // Find linked parent entry if this is a payment voucher (exclude sibling payment/receipt vouchers)
    const linkedParent =
      isPaymentVoucher && selectedVoucher.transactionId
        ? normalizedEntries.find((e) => {
            if (e.id === selectedVoucher.id) return false;
            const eCat = String(e.category || '').toLowerCase();
            if (eCat.includes('payment') || eCat.includes('receipt')) return false;
            return (
              e.transactionId === selectedVoucher.transactionId ||
              (selectedVoucher.raw?.relatedEntryId &&
                (String(e.raw?.rawId ?? e.raw?.id) === String(selectedVoucher.raw.relatedEntryId) ||
                  e.id ===
                    `LDG-${String(selectedVoucher.raw.relatedEntryId).padStart(4, '0')}`))
            );
          })
        : null;

    let originalAmount = 0;
    let thisVoucherPayment = 0;
    let totalPaidSoFar = 0;
    let remainingBalance = 0;

    if (isPaymentVoucher) {
      thisVoucherPayment = Math.max(
        Number(selectedVoucher.debit || 0),
        Number(selectedVoucher.credit || 0)
      );
      originalAmount = linkedParent
        ? Math.max(Number(linkedParent.debit || 0), Number(linkedParent.credit || 0))
        : Number(selectedVoucher.raw?.originalAmount || thisVoucherPayment);
      totalPaidSoFar = linkedParent
        ? Number(linkedParent.settledAmount || 0)
        : Number(selectedVoucher.raw?.paidAmount || thisVoucherPayment);
      remainingBalance = linkedParent
        ? Number(linkedParent.outstandingAmount || 0)
        : Math.max(0, originalAmount - totalPaidSoFar);
    } else {
      originalAmount = Number(
        selectedVoucher.raw?.originalAmount !== undefined && selectedVoucher.raw?.originalAmount !== null
          ? selectedVoucher.raw.originalAmount
          : Math.max(Number(selectedVoucher.debit || 0), Number(selectedVoucher.credit || 0))
      );
      totalPaidSoFar = Number(
        selectedVoucher.raw?.paidAmount !== undefined && selectedVoucher.raw?.paidAmount !== null
          ? selectedVoucher.raw.paidAmount
          : (selectedVoucher.settledAmount || 0)
      );
      thisVoucherPayment = totalPaidSoFar;
      remainingBalance =
        selectedVoucher.outstandingAmount !== undefined &&
        selectedVoucher.outstandingAmount !== null
          ? Number(selectedVoucher.outstandingAmount)
          : Math.max(0, originalAmount - totalPaidSoFar);
    }

    const paymentMethod =
      selectedVoucher.paymentMode ||
      selectedVoucher.raw?.paymentMode ||
      (selectedVoucher.description?.includes('UPI')
        ? 'UPI / IMPS'
        : selectedVoucher.description?.includes('Cash')
        ? 'Cash'
        : selectedVoucher.description?.includes('Cheque')
        ? 'Cheque'
        : 'NEFT / RTGS');

    const referenceId =
      selectedVoucher.referenceNo ||
      selectedVoucher.raw?.referenceNo ||
      selectedVoucher.transactionId ||
      '—';

    const remarks =
      selectedVoucher.description ||
      `Accounting entry for ${selectedVoucher.partyName} (${selectedVoucher.category})`;

    return {
      isPaymentVoucher,
      originalAmount,
      thisVoucherPayment,
      totalPaidSoFar,
      remainingBalance,
      paymentMethod,
      referenceId,
      remarks,
    };
  }, [selectedVoucher, normalizedEntries]);

  const linkedPayments = useMemo(() => {
    if (!selectedVoucher) return [];

    // Prioritize direct payment installments history from backend
    const rawHistory = selectedVoucher.raw?.paymentHistory || selectedVoucher.raw?.payments;
    if (Array.isArray(rawHistory) && rawHistory.length > 0) {
      return rawHistory.map((p, idx) => ({
        id: p.paymentCode || (p.id ? `PAY-${p.id}` : `PAY-${idx + 1}`),
        date: p.paymentDate || p.createdAt || selectedVoucher.date,
        paymentMode: p.paymentMode || 'NEFT / RTGS',
        referenceNo: p.referenceNo || p.transactionId || '—',
        debit: Number(p.paymentAmount ?? p.amount ?? 0),
        credit: 0,
        paymentAmount: Number(p.paymentAmount ?? p.amount ?? 0),
        balanceAfter: p.balanceAfter,
        status: p.status || 'Settled',
      }));
    }

    const parentId = selectedVoucher.raw?.id || selectedVoucher.id;
    const parentTxId = selectedVoucher.transactionId;
    const targetParentId = selectedVoucher.raw?.relatedEntryId || parentId;
    const targetTxId = selectedVoucher.transactionId;

    return normalizedEntries.filter((e) => {
      const isPayOrRcpt =
        e.category?.toLowerCase().includes('payment') ||
        e.category?.toLowerCase().includes('receipt');
      if (!isPayOrRcpt) return false;

      const matchesTxId =
        targetTxId &&
        targetTxId !== '—' &&
        (e.transactionId === targetTxId ||
          e.referenceNo === targetTxId ||
          e.description?.includes(targetTxId));
      const matchesRelatedId =
        targetParentId &&
        ((e.raw?.relatedEntryId && String(e.raw.relatedEntryId) === String(targetParentId)) ||
          e.id === `LDG-${String(targetParentId).padStart(4, '0')}` ||
          (e.raw?.id && String(e.raw.id) === String(targetParentId)));

      return matchesTxId || matchesRelatedId;
    });
  }, [selectedVoucher, normalizedEntries]);

  const handleFilterChange = (key, value) => {
    setFilters((prev) => ({ ...prev, [key]: value }));
    pagination.goToPage(1);
  };

  const handleResetFilters = () => {
    setSearchQuery('');
    handleSubLedgerSelect('All');
    setFilters({
      datePreset: 'All Time',
      category: 'All',
      partyCategory: 'All',
      partyName: 'All',
      entrySide: 'All',
      status: 'All',
    });
    pagination.goToPage(1);
  };

  const handleSettleButtonClick = (row) => {
    if (customSettlementModal && onQuickSettleRow) {
      onQuickSettleRow(row.raw || row);
      return;
    }
    setSettlingEntry(row);
    setSettleError(null);
    setIsSubmittingSettle(false);
    const origAmt = Number(row.raw?.originalAmount) || Math.max(Number(row.debit || 0), Number(row.credit || 0));
    const paidAmt = Number(row.raw?.paidAmount ?? row.settledAmount ?? 0);
    const defaultAmt =
      row.outstandingAmount > 0
        ? row.outstandingAmount
        : Math.max(0, origAmt - paidAmt);
    setSettleAmount(String(defaultAmt || ''));
    setSettleMode('NEFT / RTGS');
    setSettleRef(row.transactionId ? `UTR-${row.transactionId}` : '');
    setSettleNotes(`Settlement against ${row.transactionId}`);
  };

  const handleConfirmBuiltInSettle = async (e) => {
    e.preventDefault();
    if (!settlingEntry || !onQuickSettleRow || isSubmittingSettle) return;
    const amount = Number(settleAmount) || 0;
    const origAmt = Number(settlingEntry.raw?.originalAmount) || Math.max(
      Number(settlingEntry.debit || 0),
      Number(settlingEntry.credit || 0)
    );
    const paidAmt = Number(settlingEntry.raw?.paidAmount ?? settlingEntry.settledAmount ?? 0);
    const maxAllowed =
      settlingEntry.outstandingAmount > 0
        ? settlingEntry.outstandingAmount
        : Math.max(0, origAmt - paidAmt);
    if (amount <= 0) {
      setSettleError('Settlement amount must be greater than zero.');
      return;
    }
    if (amount > maxAllowed) {
      setSettleError(`Settlement amount cannot exceed current outstanding of ${formatCurrency(maxAllowed)}.`);
      return;
    }

    try {
      setIsSubmittingSettle(true);
      setSettleError(null);
      await Promise.resolve(
        onQuickSettleRow(settlingEntry.raw || settlingEntry, amount, {
          paymentMode: settleMode,
          notes: settleNotes,
          referenceNo: settleRef || settlingEntry.transactionId,
        })
      );
      setSettlingEntry(null);
    } catch (err) {
      setSettleError(err?.message || 'Settlement failed. Please try again.');
    } finally {
      setIsSubmittingSettle(false);
    }
  };

  const handleExportCSV = () => {
    const csvColumns = [
      { key: 'date', label: 'Date' },
      { key: 'id', label: 'Voucher ID' },
      { key: 'transactionId', label: 'Transaction ID' },
      { key: 'category', label: 'Ledger Category' },
      { key: 'description', label: 'Description' },
      { key: 'partyName', label: 'Party Name' },
      { key: 'partyCategory', label: 'Party Category' },
      { key: 'debit', label: 'Debit (INR)' },
      { key: 'credit', label: 'Credit (INR)' },
      ...(showProcessingExpenses
        ? [{ key: 'processingExpenses', label: 'Processing Expenses (INR)' }]
        : []),
      { key: 'runningBalance', label: 'Running Balance (INR)' },
      { key: 'expectedPaymentDate', label: 'Expected Payment Date' },
      { key: 'status', label: 'Status' },
    ];
    exportToCSV(
      filteredEntries,
      csvColumns,
      `${exportFilePrefix}_${activeSubLedger}`
    );
  };

  const handlePrintLedger = () => {
    printDocumentSummary({
      title: `${title} (${activeSubLedger})`,
      subtitle: `Total Entries: ${filteredEntries.length} | Generated on ${formatDate(new Date())}`,
      metadata: summaryCards.map((c) => ({
        label: c.title,
        value: c.value,
      })),
      items: filteredEntries.map((e) => ({
        Date: formatDate(e.date),
        'Txn ID': e.transactionId,
        Category: e.category,
        Party: `${e.partyName} (${e.partyCategory})`,
        'Debit (Dr)': formatCurrency(e.debit || 0),
        'Credit (Cr)': formatCurrency(e.credit || 0),
        'Running Bal': `${formatCurrency(Math.abs(e.runningBalance || 0))} (${
          e.balanceLabel
        })`,
        Status: e.status,
      })),
    });
  };

  const handlePrintVoucher = (entry) => {
    if (!entry) return;
    const fin = selectedVoucherFinancials || {
      originalAmount: Math.max(entry.debit, entry.credit),
      thisVoucherPayment: entry.settledAmount,
      totalPaidSoFar: entry.settledAmount,
      remainingBalance: entry.outstandingAmount,
      paymentMethod: entry.paymentMode || 'NEFT / RTGS',
      referenceId: entry.referenceNo || entry.transactionId,
      remarks: entry.description,
    };

    printDocumentSummary({
      title: `Accounting Ledger Voucher – ${entry.id}`,
      subtitle: `Reference Transaction: ${entry.transactionId} | Posting Date: ${formatDate(
        entry.date
      )}`,
      metadata: [
        { label: 'Ledger Voucher ID', value: entry.id },
        { label: 'Transaction Reference', value: entry.transactionId },
        { label: 'Ledger Category', value: entry.category },
        { label: 'Party Name', value: entry.partyName },
        {
          label: 'Party ID & Category',
          value: `${entry.partyId} (${entry.partyCategory})`,
        },
        { label: 'Posting Date', value: formatDate(entry.date) },
        {
          label: 'Expected Settlement Date',
          value: formatDate(entry.expectedPaymentDate),
        },
        { label: 'Settlement Status', value: entry.status },
        { label: 'Payment Method', value: fin.paymentMethod },
        { label: 'Payment Reference / UTR', value: fin.referenceId },
        {
          label: 'Original Transaction Amount',
          value: formatCurrency(fin.originalAmount),
        },
        {
          label: "This Voucher's Payment Amount",
          value: formatCurrency(fin.thisVoucherPayment),
        },
        {
          label: 'Total Paid So Far',
          value: formatCurrency(fin.totalPaidSoFar),
        },
        {
          label: 'Remaining Outstanding Balance',
          value: formatCurrency(fin.remainingBalance),
        },
        {
          label: 'Running Balance After Entry',
          value: `${formatCurrency(Math.abs(entry.runningBalance || 0))} (${
            entry.balanceLabel || 'Bal'
          })`,
        },
      ],
      items: [
        {
          Particulars: entry.description,
          'Debit (Dr)': formatCurrency(entry.debit || 0),
          'Credit (Cr)': formatCurrency(entry.credit || 0),
          'Total Paid': formatCurrency(fin.totalPaidSoFar),
          'Remaining Bal': formatCurrency(fin.remainingBalance),
          ...(showProcessingExpenses
            ? {
                'Processing Exp': formatCurrency(
                  entry.processingExpenses || 0
                ),
              }
            : {}),
        },
      ],
    });
  };

  const filterConfig = [
    {
      key: 'datePreset',
      label: 'Date Range',
      value: filters.datePreset,
      options: [
        { label: 'All Time', value: 'All Time' },
        { label: 'Today', value: 'Today' },
        { label: 'Yesterday', value: 'Yesterday' },
        { label: 'Last 7 Days', value: 'Last 7 Days' },
        { label: 'This Month', value: 'This Month' },
        { label: 'Last Month', value: 'Last Month' },
      ],
    },
    {
      key: 'category',
      label: 'Transaction Type',
      value: filters.category,
      options: [
        { label: 'All Ledger Categories', value: 'All' },
        ...availableLedgerCategories.map((c) => ({ label: c, value: c })),
      ],
    },
    {
      key: 'partyCategory',
      label: 'Party Category',
      value: filters.partyCategory,
      options: [
        { label: 'All Party Categories', value: 'All' },
        ...partyCategories.map((c) => ({ label: c, value: c })),
      ],
    },
    {
      key: 'partyName',
      label: 'Party Name',
      value: filters.partyName,
      options: [
        { label: 'All Parties', value: 'All' },
        ...uniqueParties.map((p) => ({ label: p, value: p })),
      ],
    },
    {
      key: 'entrySide',
      label: 'Debit / Credit',
      value: filters.entrySide,
      options: [
        { label: 'Both Debit & Credit', value: 'All' },
        { label: 'Debit Entries Only (Dr)', value: 'Debit' },
        { label: 'Credit Entries Only (Cr)', value: 'Credit' },
      ],
    },
    {
      key: 'status',
      label: 'Payment Status',
      value: filters.status,
      options: [
        { label: 'All Statuses', value: 'All' },
        ...statusOptions.map((s) => ({ label: s, value: s })),
      ],
    },
  ];

  const isMiddleman = portal === 'middleman';

  const columns = [
    {
      key: 'date',
      label: 'Date',
      sortable: true,
      className: isMiddleman ? 'min-w-[110px] py-3.5 whitespace-nowrap' : '',
      render: (row) => (
        <span className="font-medium text-xs whitespace-nowrap">
          {formatDate(row.date)}
        </span>
      ),
    },
    {
      key: 'transactionId',
      label: 'Transaction ID',
      sortable: true,
      className: isMiddleman ? 'min-w-[185px] py-3.5 whitespace-nowrap' : '',
      render: (row) => (
        <div className={isMiddleman ? 'space-y-0.5' : ''}>
          <span className="font-bold text-brand-primary block whitespace-nowrap">
            {row.transactionId}
          </span>
          <span
            className={`text-[11px] font-mono text-brand-muted block ${isMiddleman ? 'max-w-[210px] truncate' : ''}`}
            title={isMiddleman ? `${row.id} • ${row.category}` : undefined}
          >
            {row.id} • {row.category}
          </span>
        </div>
      ),
    },
    {
      key: 'description',
      label: 'Description',
      className: isMiddleman ? 'min-w-[210px] max-w-[260px] py-3.5' : '',
      render: (row) => (
        <p
          className={`text-xs text-brand-text leading-snug ${isMiddleman ? 'line-clamp-2' : 'max-w-xs'}`}
          title={isMiddleman ? row.description : undefined}
        >
          {row.description}
        </p>
      ),
    },
    {
      key: 'partyName',
      label: 'Party Name',
      sortable: true,
      className: isMiddleman ? 'min-w-[155px] max-w-[200px] py-3.5' : '',
      render: (row) => (
        <div className={isMiddleman ? 'space-y-0.5 min-w-0' : ''}>
          <span
            className={`font-semibold text-brand-text block ${isMiddleman ? 'truncate' : ''}`}
            title={isMiddleman ? row.partyName : undefined}
          >
            {row.partyName}
          </span>
          <span className="text-[10px] font-mono text-brand-muted block whitespace-nowrap">
            {row.partyId}
          </span>
        </div>
      ),
    },
    {
      key: 'partyCategory',
      label: 'Party Category',
      align: isMiddleman ? 'center' : undefined,
      className: isMiddleman ? 'min-w-[125px] py-3.5 whitespace-nowrap' : '',
      render: (row) => <VendorStatusBadge status={row.partyCategory} />,
    },
    {
      key: 'debit',
      label: 'Debit (Dr)',
      align: 'right',
      sortable: true,
      className: isMiddleman ? 'min-w-[120px] py-3.5 whitespace-nowrap' : '',
      render: (row) =>
        row.debit > 0 ? (
          <span className="font-bold text-brand-text whitespace-nowrap">
            {formatCurrency(row.debit)}
          </span>
        ) : (
          <span className="text-brand-muted">—</span>
        ),
    },
    {
      key: 'credit',
      label: 'Credit (Cr)',
      align: 'right',
      sortable: true,
      className: isMiddleman ? 'min-w-[120px] py-3.5 whitespace-nowrap' : '',
      render: (row) =>
        row.credit > 0 ? (
          <span className="font-bold text-brand-primary whitespace-nowrap">
            {formatCurrency(row.credit)}
          </span>
        ) : (
          <span className="text-brand-muted">—</span>
        ),
    },
    ...(showProcessingExpenses
      ? [
          {
            key: 'processingExpenses',
            label: 'Processing Expenses',
            align: 'right',
            render: (row) =>
              row.processingExpenses > 0 ? (
                <span className="font-semibold text-brand-warning">
                  {formatCurrency(row.processingExpenses)}
                </span>
              ) : (
                <span className="text-brand-muted">—</span>
              ),
          },
        ]
      : []),
    {
      key: 'runningBalance',
      label: 'Running Balance',
      align: 'right',
      className: isMiddleman ? 'min-w-[140px] py-3.5 whitespace-nowrap' : '',
      render: (row) => (
        <div className="text-right whitespace-nowrap">
          <span className="font-bold text-brand-text block">
            {formatCurrency(Math.abs(row.runningBalance || 0))}
          </span>
          <span className="text-[10px] font-semibold uppercase tracking-wider text-brand-primary block">
            {row.balanceLabel || 'Party Bal'}
          </span>
        </div>
      ),
    },
    {
      key: 'expectedPaymentDate',
      label: 'Expected Payment Date',
      className: isMiddleman ? 'min-w-[165px] py-3.5 whitespace-nowrap' : '',
      render: (row) => (
        <span className="text-xs whitespace-nowrap">
          {formatDate(row.expectedPaymentDate)}
        </span>
      ),
    },
    {
      key: 'status',
      label: 'Status',
      align: isMiddleman ? 'center' : undefined,
      className: isMiddleman ? 'min-w-[120px] py-3.5 whitespace-nowrap' : '',
      render: (row) => <VendorStatusBadge status={row.status} />,
    },
    {
      key: 'actions',
      label: 'Actions',
      align: 'right',
      className: isMiddleman ? 'min-w-[340px] py-3.5 whitespace-nowrap' : '',
      render: (row) => {
        const allowSettle = canSettleRow
          ? canSettleRow(row.raw) || canSettleRow(row)
          : row.status !== 'Paid' &&
            row.status !== 'Fully Paid' &&
            row.status !== 'Settled' &&
            (row.outstandingAmount > 0 ||
              row.status === 'Unpaid' ||
              row.status === 'Partial' ||
              row.status === 'Partially Paid' ||
              row.status === 'Pending' ||
              row.status === 'Overdue');

        const isPartiallyPaid =
          row.status === 'Partially Paid' ||
          row.status === 'Partial' ||
          Number(row.settledAmount) > 0;

        const allowDelete = Boolean(
          onDeleteRow && (canDeleteRow ? canDeleteRow(row.raw || row) : false)
        );

        if (isMiddleman) {
          return (
            <div className="inline-flex items-center justify-end gap-2">
              <div className="w-[178px] flex items-center justify-end shrink-0">
                {allowSettle && onQuickSettleRow ? (
                  <button
                    type="button"
                    onClick={() => handleSettleButtonClick(row)}
                    className="inline-flex items-center justify-center gap-1.5 px-2.5 h-8 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer whitespace-nowrap shrink-0"
                    title={isPartiallyPaid ? 'Settle Remaining Balance' : 'Record Settlement Payment'}
                  >
                    <CreditCard className="w-3.5 h-3.5 shrink-0" />
                    <span>{isPartiallyPaid ? 'Settle Remaining Amount' : 'Settle / Pay'}</span>
                  </button>
                ) : (
                  <span className="h-8" aria-hidden="true" />
                )}
              </div>

              <div className="w-[86px] flex items-center justify-center shrink-0">
                <button
                  type="button"
                  onClick={() => setSelectedVoucherId(row.id)}
                  className="inline-flex items-center justify-center gap-1.5 w-full h-8 px-2.5 text-xs font-semibold rounded-lg bg-brand-light text-brand-primary hover:bg-brand-primary hover:text-white transition-colors cursor-pointer whitespace-nowrap shrink-0"
                  title="View Voucher Details"
                >
                  <Eye className="w-3.5 h-3.5 shrink-0" />
                  <span>Voucher</span>
                </button>
              </div>

              <div className="w-8 h-8 flex items-center justify-center shrink-0">
                {allowDelete ? (
                  <button
                    type="button"
                    onClick={() => onDeleteRow(row.raw || row)}
                    className="inline-flex items-center justify-center w-8 h-8 rounded-lg text-rose-600 border border-rose-200 bg-rose-50/70 hover:bg-rose-100 transition-colors cursor-pointer shrink-0"
                    title="Delete Manual Ledger Entry"
                    aria-label="Delete Manual Ledger Entry"
                  >
                    <Trash2 className="w-4 h-4" />
                  </button>
                ) : (
                  <span className="w-8 h-8" aria-hidden="true" />
                )}
              </div>
            </div>
          );
        }

        return (
          <div className="flex items-center justify-end gap-1.5">
            {allowSettle && onQuickSettleRow && (
              <button
                type="button"
                onClick={() => handleSettleButtonClick(row)}
                className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
                title={isPartiallyPaid ? 'Settle Remaining Balance' : 'Record Settlement Payment'}
              >
                <CreditCard className="w-3.5 h-3.5" />
                {isPartiallyPaid ? 'Settle Remaining Amount' : 'Settle / Pay'}
              </button>
            )}
            <button
              type="button"
              onClick={() => setSelectedVoucherId(row.id)}
              className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-semibold rounded-lg bg-brand-light text-brand-primary hover:bg-brand-primary hover:text-white transition-colors cursor-pointer"
              title="View Voucher Details"
            >
              <Eye className="w-3.5 h-3.5" />
              Voucher
            </button>
            {allowDelete && (
              <button
                type="button"
                onClick={() => onDeleteRow(row.raw || row)}
                className="inline-flex items-center justify-center p-1.5 rounded-lg text-rose-600 hover:bg-rose-50 transition-colors cursor-pointer"
                title="Delete Manual Ledger Entry"
              >
                <Trash2 className="w-3.5 h-3.5" />
              </button>
            )}
          </div>
        );
      },
    },
  ];

  const dashboardPath =
    portal === 'middleman' ? '/middleman/dashboard' : '/vendor/dashboard';
  const portalLabel =
    portal === 'middleman' ? 'Middleman Portal' : 'Vendor Portal';

  return (
    <div className="space-y-6">
      {/* Unified Portal-Aware Header */}
      <div>
        <nav
          aria-label="Breadcrumb"
          className="flex items-center gap-1.5 text-xs text-brand-muted mb-2"
        >
          <Link
            to={dashboardPath}
            className="inline-flex items-center gap-1 text-brand-muted hover:text-brand-primary transition-colors font-medium"
          >
            <Home className="w-3.5 h-3.5 text-brand-primary" />
            <span className="hidden sm:inline">{portalLabel}</span>
          </Link>
          <ChevronRight className="w-3.5 h-3.5 text-brand-border shrink-0" />
          <span className="font-semibold text-brand-primary truncate">
            My Ledger
          </span>
        </nav>

        <div className="flex flex-col lg:flex-row lg:items-center lg:justify-between gap-4 bg-brand-surface p-5 rounded-2xl border border-brand-border shadow-2xs">
          <div className="flex items-start gap-3.5">
            <div className="w-11 h-11 rounded-xl bg-brand-light text-brand-primary flex items-center justify-center shrink-0 border border-brand-secondary/30">
              <BookOpen className="w-6 h-6" />
            </div>
            <div>
              <div className="flex flex-wrap items-center gap-2.5">
                <h1 className="text-xl sm:text-2xl font-bold text-brand-primary tracking-tight">
                  {title}
                </h1>
                <span className="px-2.5 py-0.5 rounded-full text-xs font-semibold bg-brand-light text-brand-primary border border-brand-secondary/30">
                  {filteredEntries.length} Vouchers
                </span>
              </div>
              {subtitle && (
                <p className="text-xs sm:text-sm text-brand-muted mt-1">
                  {subtitle}
                </p>
              )}
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2.5 shrink-0">
            {headerSettlementActions}
            <VendorExportMenu
              onExportCSV={handleExportCSV}
              onPrint={handlePrintLedger}
              label="Download / Print Statement"
            />
          </div>
        </div>
      </div>

      {/* Unified Summary KPI Cards */}
      {summaryCards.length > 0 && (
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
          {summaryCards.map((card, i) => {
            const IconComp =
              typeof card.icon === 'string'
                ? ICON_MAP[card.icon] || BookOpen
                : card.icon || BookOpen;
            return (
              <VendorStatCard
                key={card.title || i}
                title={card.title}
                value={card.value}
                subtitle={card.subtitle}
                icon={IconComp}
              />
            );
          })}
        </div>
      )}

      {/* Sub-Ledger Separation Tabs */}
      <div className="bg-brand-surface border border-brand-border rounded-xl p-2 flex flex-wrap items-center gap-2 shadow-xs">
        {subLedgerTabs.map((tab) => {
          const active = activeSubLedger === tab.id;
          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => {
                handleSubLedgerSelect(tab.id);
                pagination.goToPage(1);
              }}
              className={`px-3.5 py-2 rounded-lg text-xs font-bold transition-colors cursor-pointer ${
                active
                  ? 'bg-brand-primary text-white shadow-xs'
                  : 'text-brand-muted hover:bg-brand-light/50 hover:text-brand-primary'
              }`}
            >
              {tab.label}
            </button>
          );
        })}
      </div>

      {/* Date-Wise Totals Summary Strip */}
      {dateWiseTotals.length > 0 && (
        <div className="bg-brand-surface border border-brand-border rounded-xl p-4 shadow-xs">
          <div className="flex items-center justify-between mb-3">
            <h3 className="text-xs font-bold uppercase tracking-wider text-brand-text flex items-center gap-1.5">
              <Calendar className="w-4 h-4 text-brand-primary" />
              Date-Wise Financial Totals (Recent Posting Days)
            </h3>
            <span className="text-[11px] text-brand-muted">
              Payables (Cr) and Receivables (Dr) tracked with strict account
              separation
            </span>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6 gap-3">
            {dateWiseTotals.map((day) => (
              <div
                key={day.date}
                className="p-3 rounded-lg bg-brand-background border border-brand-border text-xs space-y-1"
              >
                <div className="flex items-center justify-between font-bold text-brand-primary">
                  <span>{formatDate(day.date)}</span>
                  <span className="text-[10px] px-1.5 py-0.5 rounded bg-brand-light">
                    {day.count} Vouchers
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-brand-muted">Debit (Dr):</span>
                  <span className="font-semibold text-brand-text">
                    {formatCurrency(day.totalDebit)}
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-brand-muted">Credit (Cr):</span>
                  <span className="font-semibold text-brand-primary">
                    {formatCurrency(day.totalCredit)}
                  </span>
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Search & Filters */}
      <div className="bg-brand-surface border border-brand-border rounded-xl p-4 space-y-4 shadow-xs">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-3">
          <div className="w-full md:w-96">
            <VendorSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search Voucher ID, Transaction ID, Party Name, Description..."
            />
          </div>
          <div className="text-xs text-brand-muted">
            Showing <strong>{filteredEntries.length}</strong> ledger postings
          </div>
        </div>

        <VendorFilters
          filters={filterConfig}
          onFilterChange={handleFilterChange}
          onReset={handleResetFilters}
        />
      </div>

      {/* Unified Ledger Table */}
      <div className="bg-brand-surface border border-brand-border rounded-xl overflow-hidden shadow-xs">
        <VendorDataTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
          enablePagination={false}
          emptyTitle="No Ledger Entries Found"
          emptyDescription="Adjust your sub-ledger tab or filter criteria to view financial postings."
          emptyIcon={BookOpen}
          onResetFilters={handleResetFilters}
        />
        <VendorPagination {...pagination} />
      </div>

      {/* Voucher Details Modal */}
      {(() => {
        const VoucherModalTag = isMiddleman ? MiddlemanLedgerModal : VendorModal;
        return (
          <VoucherModalTag
            isOpen={Boolean(selectedVoucher)}
            onClose={() => setSelectedVoucherId(null)}
            title={`Accounting Voucher Details – ${selectedVoucher?.id || ''}`}
            subtitle={
              selectedVoucher
                ? `Category: ${selectedVoucher.category} | Reference ID: ${selectedVoucher.transactionId}`
                : ''
            }
            size="lg"
            footer={
              selectedVoucher && (
                <div className="flex items-center justify-between w-full">
                  <button
                    type="button"
                    onClick={() => handlePrintVoucher(selectedVoucher)}
                    className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
                  >
                    <Printer className="w-3.5 h-3.5" />
                    Print Accounting Voucher
                  </button>

                  <button
                    type="button"
                    onClick={() => setSelectedVoucherId(null)}
                    className="px-4 py-2 text-xs font-semibold rounded-lg border border-brand-border text-brand-text hover:bg-brand-background cursor-pointer"
                  >
                    Close
                  </button>
                </div>
              )
            }
          >
        {selectedVoucher && selectedVoucherFinancials && (
          <div className="space-y-4 text-xs">
            {/* Header Badge Strip */}
            <div className="p-4 rounded-xl bg-brand-light/40 border border-brand-primary/30 flex flex-wrap items-center justify-between gap-3">
              <div>
                <span className="text-brand-muted block">
                  Ledger Voucher & Reference
                </span>
                <span className="text-sm font-extrabold text-brand-primary">
                  {selectedVoucher.id} • {selectedVoucher.transactionId}
                </span>
              </div>
              <div className="flex items-center gap-2">
                <VendorStatusBadge status={selectedVoucher.partyCategory} />
                <VendorStatusBadge status={selectedVoucher.status} />
              </div>
            </div>

            {/* 4 Financial KPI Cards (Original, Paid This Voucher, Total Paid, Remaining Balance) */}
            <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
              <div className="p-3.5 rounded-xl border border-brand-border bg-brand-background/60 shadow-2xs">
                <span className="text-[11px] font-semibold text-brand-muted block">
                  1. Original Amount
                </span>
                <span className="text-base font-extrabold text-brand-text block mt-0.5">
                  {formatCurrency(selectedVoucherFinancials.originalAmount)}
                </span>
                <span className="text-[10px] text-brand-muted">
                  Full transaction value
                </span>
              </div>

              <div className="p-3.5 rounded-xl border border-brand-border bg-brand-light/20 shadow-2xs">
                <span className="text-[11px] font-semibold text-brand-primary block">
                  {selectedVoucherFinancials.isPaymentVoucher ? '2. Voucher Payment' : '2. Paid Amount (To Date)'}
                </span>
                <span className="text-base font-extrabold text-brand-primary block mt-0.5">
                  {formatCurrency(selectedVoucherFinancials.thisVoucherPayment)}
                </span>
                <span className="text-[10px] text-brand-muted">
                  {selectedVoucherFinancials.isPaymentVoucher
                    ? 'Payment amount on voucher'
                    : 'Disbursed / paid amount to date'}
                </span>
              </div>

              <div className="p-3.5 rounded-xl border border-brand-border bg-brand-success-light/30 shadow-2xs">
                <span className="text-[11px] font-semibold text-brand-success block">
                  3. Total Paid So Far
                </span>
                <span className="text-base font-extrabold text-brand-success block mt-0.5">
                  {formatCurrency(selectedVoucherFinancials.totalPaidSoFar)}
                </span>
                <span className="text-[10px] text-brand-muted">
                  Cumulative settled payments
                </span>
              </div>

              <div className="p-3.5 rounded-xl border border-brand-border bg-brand-error-light/20 shadow-2xs">
                <span className="text-[11px] font-semibold text-brand-error block">
                  4. Remaining Balance
                </span>
                <span className="text-base font-extrabold text-brand-error block mt-0.5">
                  {formatCurrency(selectedVoucherFinancials.remainingBalance)}
                </span>
                <span className="text-[10px] text-brand-muted">
                  Outstanding balance due
                </span>
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              {/* Counterparty Details */}
              <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
                <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                  <UserCheck className="w-4 h-4 text-brand-primary" />
                  Counterparty Details
                </h4>
                <div>
                  <span className="text-brand-muted block">Party Name</span>
                  <span className="font-bold text-brand-text">
                    {selectedVoucher.partyName}
                  </span>
                </div>
                <div>
                  <span className="text-brand-muted block">
                    Party ID & Category
                  </span>
                  <span className="font-mono font-semibold text-brand-primary">
                    {selectedVoucher.partyId} ({selectedVoucher.partyCategory})
                  </span>
                </div>
                <div>
                  <span className="text-brand-muted block">
                    Ledger Category
                  </span>
                  <span className="font-semibold text-brand-text">
                    {selectedVoucher.category}
                  </span>
                </div>
              </div>

              {/* Payment & Settlement Details */}
              <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
                <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                  <CreditCard className="w-4 h-4 text-brand-primary" />
                  Payment & Settlement Details
                </h4>
                <div className="grid grid-cols-2 gap-2">
                  <div>
                    <span className="text-brand-muted block">Payment Method</span>
                    <span className="font-semibold text-brand-text">
                      {selectedVoucherFinancials.paymentMethod}
                    </span>
                  </div>
                  <div>
                    <span className="text-brand-muted block">Payment Reference / UTR</span>
                    <span className="font-mono font-semibold text-brand-primary">
                      {selectedVoucherFinancials.referenceId}
                    </span>
                  </div>
                </div>
                <div className="pt-1">
                  <span className="text-brand-muted block">Voucher Remarks / Narration</span>
                  <span className="font-medium text-brand-text">
                    {selectedVoucherFinancials.remarks}
                  </span>
                </div>
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              {/* Dates & Running Balance */}
              <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
                <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                  <Calendar className="w-4 h-4 text-brand-primary" />
                  Dates & Running Balance
                </h4>
                <div className="grid grid-cols-2 gap-2">
                  <div>
                    <span className="text-brand-muted block">Posting Date</span>
                    <span className="font-semibold">
                      {formatDate(selectedVoucher.date)}
                    </span>
                  </div>
                  <div>
                    <span className="text-brand-muted block">
                      Expected Settlement
                    </span>
                    <span className="font-semibold">
                      {formatDate(selectedVoucher.expectedPaymentDate)}
                    </span>
                  </div>
                </div>
                <div className="pt-2 border-t border-brand-border">
                  <span className="text-brand-muted block">
                    Contextual Running Balance (
                    {selectedVoucher.balanceLabel || 'Party Account'})
                  </span>
                  <span className="text-base font-extrabold text-brand-primary">
                    {formatCurrency(
                      Math.abs(selectedVoucher.runningBalance || 0)
                    )}
                  </span>
                </div>
              </div>

              {/* Double-Entry Breakdown */}
              <div className="p-4 rounded-xl border border-brand-border bg-brand-surface space-y-2">
                <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                  <Scale className="w-4 h-4 text-brand-primary" />
                  Double-Entry Posting Breakdown
                </h4>
                <div className="grid grid-cols-3 gap-2 pt-1">
                  <div className="p-2.5 rounded-lg bg-brand-background border border-brand-border">
                    <span className="text-brand-muted block text-[11px]">Debit (Dr)</span>
                    <span className="text-xs font-extrabold text-brand-text">
                      {formatCurrency(selectedVoucher.debit || 0)}
                    </span>
                  </div>
                  <div className="p-2.5 rounded-lg bg-brand-background border border-brand-border">
                    <span className="text-brand-muted block text-[11px]">Credit (Cr)</span>
                    <span className="text-xs font-extrabold text-brand-primary">
                      {formatCurrency(selectedVoucher.credit || 0)}
                    </span>
                  </div>
                  <div className="p-2.5 rounded-lg bg-brand-background border border-brand-border">
                    <span className="text-brand-muted block text-[11px]">
                      {showProcessingExpenses ? 'Processing Exp' : 'Outstanding Bal'}
                    </span>
                    <span className="text-xs font-extrabold text-brand-warning">
                      {formatCurrency(
                        showProcessingExpenses
                          ? selectedVoucher.processingExpenses || 0
                          : selectedVoucherFinancials.remainingBalance
                      )}
                    </span>
                  </div>
                </div>
              </div>
            </div>

            {/* Linked Payments & Partial Settlement History */}
            <div className="p-4 rounded-xl border border-brand-border bg-brand-background/40 space-y-3">
              <div className="flex items-center justify-between">
                <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                  <Receipt className="w-4 h-4 text-brand-primary" />
                  Payment & Settlement History
                </h4>
                <span className="text-[11px] font-semibold text-brand-muted">
                  {linkedPayments.length} Settlement Record{linkedPayments.length !== 1 ? 's' : ''}
                </span>
              </div>

              {linkedPayments.length > 0 ? (
                <div className="overflow-x-auto rounded-lg border border-brand-border bg-brand-surface">
                  <table className="w-full text-left text-xs">
                    <thead className="bg-brand-background/80 text-[11px] font-bold text-brand-muted uppercase border-b border-brand-border">
                      <tr>
                        <th className="px-3 py-2">Voucher ID</th>
                        <th className="px-3 py-2">Date</th>
                        <th className="px-3 py-2">Payment Mode</th>
                        <th className="px-3 py-2">Reference / UTR</th>
                        <th className="px-3 py-2 text-right">Amount Paid</th>
                        <th className="px-3 py-2 text-center">Status</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-brand-border">
                      {linkedPayments.map((p, idx) => {
                        const amt = Math.max(Number(p.debit || 0), Number(p.credit || 0));
                        return (
                          <tr key={p.id || idx} className="hover:bg-brand-background/40">
                            <td className="px-3 py-2 font-mono font-semibold text-brand-primary">
                              {p.id}
                            </td>
                            <td className="px-3 py-2 whitespace-nowrap">
                              {formatDate(p.date)}
                            </td>
                            <td className="px-3 py-2">
                              {p.paymentMode || 'NEFT / RTGS'}
                            </td>
                            <td className="px-3 py-2 font-mono text-[11px] text-brand-muted">
                              {p.referenceNo || p.transactionId || '—'}
                            </td>
                            <td className="px-3 py-2 text-right font-extrabold text-brand-success">
                              {formatCurrency(amt)}
                            </td>
                            <td className="px-3 py-2 text-center">
                              <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-brand-success-light/30 text-brand-success border border-brand-success/30">
                                Settled
                              </span>
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              ) : selectedVoucherFinancials.totalPaidSoFar > 0 ? (
                <div className="p-3 rounded-lg border border-brand-border bg-brand-surface flex items-center justify-between text-xs">
                  <div>
                    <span className="font-semibold text-brand-text">Payment Recorded with Transaction</span>
                    <span className="text-[11px] text-brand-muted block">Direct settlement accounted in ledger</span>
                  </div>
                  <span className="font-extrabold text-brand-success text-sm">
                    {formatCurrency(selectedVoucherFinancials.totalPaidSoFar)}
                  </span>
                </div>
              ) : (
                <div className="p-3 rounded-lg border border-brand-border bg-brand-surface text-center text-xs text-brand-muted">
                  No settlement payments recorded yet for this transaction.
                </div>
              )}
            </div>
          </div>
        )}
          </VoucherModalTag>
        );
      })()}

      {/* Custom Settlement Modal (e.g. Vendor Portal full settlement form) */}
      {customSettlementModal}

      {/* Built-in Settlement Modal (e.g. Middleman Portal settlement) */}
      {!customSettlementModal && (() => {
        const SettleModalTag = isMiddleman ? MiddlemanLedgerModal : VendorModal;
        const origAmt = settlingEntry
          ? Number(settlingEntry.raw?.originalAmount) || Math.max(
              Number(settlingEntry.debit || 0),
              Number(settlingEntry.credit || 0)
            )
          : 0;
        const prevSettled = settlingEntry
          ? Number(settlingEntry.raw?.paidAmount ?? settlingEntry.settledAmount ?? 0)
          : 0;
        const curOutstanding = settlingEntry
          ? (settlingEntry.outstandingAmount > 0
              ? Number(settlingEntry.outstandingAmount)
              : Math.max(0, origAmt - prevSettled))
          : 0;
        const numEntered = Number(settleAmount) || 0;
        const isInvalidSettle = numEntered <= 0 || numEntered > curOutstanding || isSubmittingSettle;

        return (
        <SettleModalTag
          isOpen={Boolean(settlingEntry)}
          onClose={() => setSettlingEntry(null)}
          title={`Record Financial Settlement – ${
            settlingEntry?.transactionId || ''
          }`}
          subtitle="Post supplier payment or buyer receipt directly to the Financial Ledger"
          size="md"
          footer={isMiddleman && settlingEntry ? (
            <>
              <button
                type="button"
                onClick={() => setSettlingEntry(null)}
                disabled={isSubmittingSettle}
                className="px-4 py-2 rounded-lg text-xs font-semibold border border-brand-border text-brand-text hover:bg-brand-background cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="submit"
                form="middleman-ledger-settle-form"
                disabled={isInvalidSettle}
                className={`px-5 py-2 rounded-lg text-xs font-bold text-white transition-colors cursor-pointer ${
                  isInvalidSettle
                    ? 'bg-brand-muted opacity-50 cursor-not-allowed'
                    : 'bg-brand-primary hover:bg-brand-secondary'
                }`}
              >
                {isSubmittingSettle ? 'Posting Settlement...' : 'Confirm & Post Settlement'}
              </button>
            </>
          ) : null}
        >
          {settlingEntry && (() => {
            const origAmt = Number(settlingEntry.raw?.originalAmount) || Math.max(
              Number(settlingEntry.debit || 0),
              Number(settlingEntry.credit || 0)
            );
            const prevSettled = Number(settlingEntry.raw?.paidAmount ?? settlingEntry.settledAmount ?? 0);
            const curOutstanding =
              settlingEntry.outstandingAmount > 0
                ? Number(settlingEntry.outstandingAmount)
                : Math.max(0, origAmt - prevSettled);
            const numEntered = Number(settleAmount) || 0;
            const updatedRemaining = Math.max(0, curOutstanding - numEntered);
            const isOverpaid = numEntered > curOutstanding;
            const isInvalidAmount = numEntered <= 0 || isOverpaid || isSubmittingSettle;
            const history = settlingEntry.raw?.paymentHistory || [];

            return (
              <form
                id="middleman-ledger-settle-form"
                onSubmit={handleConfirmBuiltInSettle}
                className="space-y-4 text-xs"
              >
                {settleError && (
                  <div className="p-3 rounded-lg bg-brand-error-light/30 border border-brand-error/30 text-brand-error font-medium">
                    {settleError}
                  </div>
                )}

                {/* 3 Summary Cards: Original, Previously Paid, Outstanding */}
                <div className="grid grid-cols-3 gap-2.5">
                  <div className="p-3 rounded-xl bg-brand-background border border-brand-border">
                    <span className="text-[10px] text-brand-muted block">Original Amount</span>
                    <span className="text-sm font-bold text-brand-text">
                      {formatCurrency(origAmt)}
                    </span>
                  </div>
                  <div className="p-3 rounded-xl bg-brand-success-light/30 border border-brand-success/20">
                    <span className="text-[10px] text-brand-success block">Already Settled</span>
                    <span className="text-sm font-bold text-brand-success">
                      {formatCurrency(prevSettled)}
                    </span>
                  </div>
                  <div className="p-3 rounded-xl bg-brand-error-light/20 border border-brand-error/20">
                    <span className="text-[10px] text-brand-error block">Current Outstanding</span>
                    <span className="text-sm font-bold text-brand-error">
                      {formatCurrency(curOutstanding)}
                    </span>
                  </div>
                </div>

                {/* Counterparty row */}
                <div className="px-3.5 py-2.5 rounded-lg bg-brand-light/30 border border-brand-primary/20 flex justify-between items-center">
                  <span className="text-brand-muted font-medium">Counterparty Party:</span>
                  <span className="font-bold text-brand-primary">
                    {settlingEntry.partyName} ({settlingEntry.partyCategory})
                  </span>
                </div>

                {/* Previous Payment History Installments Table if multi-installment */}
                {history.length > 0 && (
                  <div className="space-y-1.5 pt-1">
                    <span className="font-bold text-[11px] text-brand-text block">
                      Previous Payment Installments ({history.length}):
                    </span>
                    <div className="max-h-28 overflow-y-auto rounded-lg border border-brand-border bg-brand-surface">
                      <table className="w-full text-left text-[11px]">
                        <thead className="bg-brand-background text-brand-muted border-b border-brand-border sticky top-0">
                          <tr>
                            <th className="px-2.5 py-1">Code</th>
                            <th className="px-2.5 py-1">Date</th>
                            <th className="px-2.5 py-1">Mode</th>
                            <th className="px-2.5 py-1 text-right">Amount</th>
                            <th className="px-2.5 py-1 text-right">Balance After</th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-brand-border">
                          {history.map((p, idx) => (
                            <tr key={p.id || idx}>
                              <td className="px-2.5 py-1 font-mono text-brand-primary">{p.paymentCode || `PAY-${idx + 1}`}</td>
                              <td className="px-2.5 py-1 whitespace-nowrap">{String(p.paymentDate || p.createdAt || '').slice(0, 10)}</td>
                              <td className="px-2.5 py-1">{p.paymentMode || 'NEFT'}</td>
                              <td className="px-2.5 py-1 text-right font-bold text-brand-success">{formatCurrency(p.paymentAmount || p.amount)}</td>
                              <td className="px-2.5 py-1 text-right font-medium">{formatCurrency(p.balanceAfter)}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                )}

                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="block font-bold text-brand-text mb-1">
                      Settlement Amount (₹) <span className="text-brand-error">*</span>
                    </label>
                    <input
                      type="number"
                      min="1"
                      max={curOutstanding}
                      step="0.01"
                      required
                      value={settleAmount}
                      onChange={(e) => setSettleAmount(e.target.value)}
                      placeholder="Enter amount to pay"
                      className={`w-full px-3 py-2 rounded-lg border bg-brand-surface text-brand-text font-bold ${
                        isOverpaid ? 'border-brand-error ring-1 ring-brand-error' : 'border-brand-border'
                      }`}
                    />
                  </div>

                  <div>
                    <label className="block font-bold text-brand-text mb-1">
                      Payment Mode
                    </label>
                    <select
                      value={settleMode}
                      onChange={(e) => setSettleMode(e.target.value)}
                      className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                    >
                      <option value="NEFT / RTGS">NEFT / RTGS</option>
                      <option value="UPI / IMPS">UPI / IMPS</option>
                      <option value="Bank Cheque">Bank Cheque</option>
                      <option value="Cash Settlement">Cash Settlement</option>
                    </select>
                  </div>
                </div>

                {/* Dynamic Live Calculation Card */}
                <div className="p-3.5 rounded-xl border border-brand-primary/30 bg-brand-light/30 space-y-2">
                  <div className="flex justify-between items-center text-xs">
                    <span className="text-brand-muted">Payment to Post:</span>
                    <span className="font-bold text-brand-primary">
                      {formatCurrency(numEntered)}
                    </span>
                  </div>
                  <div className="flex justify-between items-center text-xs pt-1 border-t border-brand-primary/20">
                    <span className="font-semibold text-brand-text">
                      Updated Remaining Balance:
                    </span>
                    <span
                      className={`text-sm font-extrabold ${
                        updatedRemaining === 0 ? 'text-brand-success' : 'text-brand-error'
                      }`}
                    >
                      {formatCurrency(updatedRemaining)}
                    </span>
                  </div>
                  <div className="pt-1">
                    {isOverpaid ? (
                      <span className="text-[11px] font-bold text-brand-error block">
                        ⚠️ Overpayment error: Amount exceeds current outstanding balance of {formatCurrency(curOutstanding)}.
                      </span>
                    ) : updatedRemaining === 0 && numEntered > 0 ? (
                      <span className="text-[11px] font-semibold text-brand-success block">
                        ✓ Full settlement: Status will be updated to "Paid".
                      </span>
                    ) : numEntered > 0 ? (
                      <span className="text-[11px] font-semibold text-brand-warning block">
                        ℹ Partial settlement: Status will be updated to "Partially Paid" ({formatCurrency(updatedRemaining)} remaining).
                      </span>
                    ) : null}
                  </div>
                </div>

                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="block font-bold text-brand-text mb-1">
                      Bank UTR / Reference ID
                    </label>
                    <input
                      type="text"
                      value={settleRef}
                      onChange={(e) => setSettleRef(e.target.value)}
                      placeholder="e.g., UTR-2026110501"
                      className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                    />
                  </div>

                  <div>
                    <label className="block font-bold text-brand-text mb-1">
                      Settlement Narration / Notes
                    </label>
                    <input
                      type="text"
                      value={settleNotes}
                      onChange={(e) => setSettleNotes(e.target.value)}
                      placeholder="Enter remarks or payment purpose"
                      className="w-full px-3 py-2 rounded-lg border border-brand-border bg-brand-surface text-brand-text"
                    />
                  </div>
                </div>

                {!isMiddleman && (
                <div className="flex items-center justify-end gap-2.5 pt-3 border-t border-brand-border">
                  <button
                    type="button"
                    onClick={() => setSettlingEntry(null)}
                    disabled={isSubmittingSettle}
                    className="px-4 py-2 rounded-lg text-xs font-semibold border border-brand-border text-brand-text hover:bg-brand-background cursor-pointer"
                  >
                    Cancel
                  </button>
                  <button
                    type="submit"
                    disabled={isInvalidAmount}
                    className={`px-5 py-2 rounded-lg text-xs font-bold text-white transition-colors cursor-pointer ${
                      isInvalidAmount
                        ? 'bg-brand-muted opacity-50 cursor-not-allowed'
                        : 'bg-brand-primary hover:bg-brand-secondary'
                    }`}
                  >
                    {isSubmittingSettle ? 'Posting Settlement...' : 'Confirm & Post Settlement'}
                  </button>
                </div>
                )}
              </form>
            );
          })()}
        </SettleModalTag>
        );
      })()}
    </div>
  );
}

