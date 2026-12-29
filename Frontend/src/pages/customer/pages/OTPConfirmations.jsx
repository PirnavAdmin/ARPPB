import { useState, useMemo, useEffect, useRef } from 'react';
import {
  ShieldCheck,
  Clock,
  CheckCircle2,
  AlertTriangle,
  KeyRound,
  RefreshCw,
  History,
  Eye,
  XCircle,
} from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CompactOrderId from '../components/CompactOrderId';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CustomerPagination from '../components/CustomerPagination';
import CustomerModal from '../components/CustomerModal';
import CustomerStatusBadge from '../components/CustomerStatusBadge';

function formatCountdown(seconds) {
  const safe = Math.max(0, Number(seconds) || 0);
  const mins = String(Math.floor(safe / 60)).padStart(2, '0');
  const secs = String(safe % 60).padStart(2, '0');
  return `${mins}:${secs}`;
}

function isOtpActive(record, modalExpirySeconds = null) {
  if (!record) return false;
  if (record.otpStatus !== 'Pending' && record.otpStatus !== 'Sent') return false;
  if (modalExpirySeconds !== null) {
    return modalExpirySeconds > 0;
  }
  if (record.expiresAt) {
    const expiresAtMs = new Date(record.expiresAt).getTime();
    if (Number.isFinite(expiresAtMs) && expiresAtMs <= Date.now()) {
      return false;
    }
  }
  return true;
}

export function OTPConfirmations() {
  const {
    profile,
    confirmations,
    verifyOtpConfirmation,
    expireOtpConfirmation,
    resendOtpConfirmation,
    rejectOtpConfirmation,
  } = useCustomer();

  const [activeTab, setActiveTab] = useState('All');
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);
  const [otpStatusFilter, setOtpStatusFilter] = useState('All');
  const [cardStatusFilter, setCardStatusFilter] = useState('All');
  const otpListRef = useRef(null);
  const [notificationRecord, setNotificationRecord] = useState(
    () => new URLSearchParams(window.location.search).get('notificationRecord')
  );

  // Verify / Reject Modal State
  const [verifyingId, setVerifyingId] = useState(null);
  const [otpInput, setOtpInput] = useState('');
  const [expirySeconds, setExpirySeconds] = useState(0);
  const [resendCooldown, setResendCooldown] = useState(0);
  const [feedback, setFeedback] = useState(null);
  const [isRejectingMode, setIsRejectingMode] = useState(false);
  const [rejectReason, setRejectReason] = useState('');
  const [overrideDemoOtp, setOverrideDemoOtp] = useState({});

  // Audit Details Modal
  const [detailsId, setDetailsId] = useState(null);

  const verifyingRecord = useMemo(
    () => confirmations.find((c) => c.id === verifyingId) || null,
    [confirmations, verifyingId]
  );

  const detailsRecord = useMemo(
    () => confirmations.find((c) => c.id === detailsId) || null,
    [confirmations, detailsId]
  );

  const isReceivingPartyAuthorized = Boolean(
    verifyingRecord && verifyingRecord.receivingPartyRole === 'Customer'
  );

  // Live OTP expiry countdown while Verify Modal is open
  useEffect(() => {
    if (!verifyingRecord) return undefined;
    if (
      verifyingRecord.otpStatus !== 'Pending' &&
      verifyingRecord.otpStatus !== 'Sent'
    ) {
      return undefined;
    }

    const timer = setInterval(() => {
      setExpirySeconds((prev) => {
        if (prev <= 1) {
          clearInterval(timer);
          expireOtpConfirmation(verifyingRecord.id);
          setOverrideDemoOtp((curr) => {
            if (!curr[verifyingRecord.id]) return curr;
            const next = { ...curr };
            delete next[verifyingRecord.id];
            return next;
          });
          return 0;
        }
        return prev - 1;
      });
    }, 1000);

    return () => clearInterval(timer);
  }, [verifyingRecord, expireOtpConfirmation]);

  // Live Resend OTP cooldown countdown
  useEffect(() => {
    if (resendCooldown <= 0) return undefined;
    const timer = setInterval(() => {
      setResendCooldown((prev) => Math.max(0, prev - 1));
    }, 1000);
    return () => clearInterval(timer);
  }, [resendCooldown]);

  const stats = useMemo(() => {
    const total = confirmations.length;
    const pending = confirmations.filter(
      (c) => c.otpStatus === 'Pending' || c.otpStatus === 'Sent'
    ).length;
    const confirmed = confirmations.filter((c) =>
      ['Confirmed', 'Verified', 'Not Required', 'Bypassed'].includes(c.otpStatus)
    ).length;
    const failedOrOther = confirmations.filter((c) =>
      ['Failed', 'Expired', 'Rejected', 'Cancelled'].includes(c.otpStatus)
    ).length;
    return { total, pending, confirmed, failedOrOther };
  }, [confirmations]);

  const filteredConfirmations = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    return confirmations.filter((c) => {
      if (notificationRecord && ![c.id, c.transactionId, c.orderId, c.displayOrderId].some((value) => String(value || '').toLowerCase() === notificationRecord.toLowerCase())) return false;
      if (activeTab === 'Pending' && !['Pending', 'Sent'].includes(c.otpStatus)) {
        return false;
      }
      if (
        activeTab === 'Confirmed' &&
        !['Confirmed', 'Verified', 'Not Required', 'Bypassed'].includes(c.otpStatus)
      ) {
        return false;
      }
      if (
        activeTab === 'Action Needed' &&
        !(cardStatusFilter === 'Closed'
          ? ['Expired', 'Failed', 'Rejected', 'Cancelled']
          : ['Pending', 'Sent', 'Expired', 'Failed']
        ).includes(c.otpStatus)
      ) {
        return false;
      }
      if (
        cardStatusFilter === 'Pending' &&
        !['Pending', 'Sent'].includes(c.otpStatus)
      ) {
        return false;
      }
      if (
        cardStatusFilter === 'Verified' &&
        !['Confirmed', 'Verified', 'Not Required', 'Bypassed'].includes(c.otpStatus)
      ) {
        return false;
      }
      if (
        cardStatusFilter === 'Closed' &&
        !['Expired', 'Failed', 'Rejected', 'Cancelled'].includes(c.otpStatus)
      ) {
        return false;
      }
      if (otpStatusFilter !== 'All' && c.otpStatus !== otpStatusFilter) {
        return false;
      }
      if (q) {
        const hit = [
          c.id,
          c.displayOrderId,
          c.transactionId,
          c.orderId,
          c.product,
        ]
          .filter(Boolean)
          .some((v) => String(v).toLowerCase().includes(q));
        if (!hit) return false;
      }
      return true;
    });
  }, [confirmations, activeTab, cardStatusFilter, otpStatusFilter, debouncedSearch, notificationRecord]);

  const pagination = usePagination(filteredConfirmations, 8);

  const openVerifyModal = (record, rejectDirectly = false) => {
    setVerifyingId(record.id);
    setOtpInput('');
    const remainingFromServer = record.expiresAt
      ? Math.max(0, Math.floor((new Date(record.expiresAt).getTime() - Date.now()) / 1000))
      : Math.max(0, Number(record.expirySecondsRemaining) || 0);
    setExpirySeconds(
      ['Expired', 'Confirmed', 'Verified'].includes(record.otpStatus)
        ? 0
        : remainingFromServer
    );
    setResendCooldown(0);
    setFeedback(null);
    setIsRejectingMode(rejectDirectly);
    setRejectReason('');
  };

  const handleConfirmPurchase = async (e) => {
    e.preventDefault();
    if (!verifyingRecord) return;
    const result = await verifyOtpConfirmation(verifyingRecord.id, otpInput);
    setFeedback(result);
    if (result && result.success) {
      setExpirySeconds(0);
      setOverrideDemoOtp((curr) => {
        if (!curr[verifyingRecord.id]) return curr;
        const next = { ...curr };
        delete next[verifyingRecord.id];
        return next;
      });
    }
  };

  const handleResendOtp = async (record) => {
    if (!record || resendCooldown > 0) return;
    const newCode = await resendOtpConfirmation(record.id);
    setResendCooldown(30);
    if (newCode) {
      setOverrideDemoOtp((prev) => ({ ...prev, [record.id]: newCode }));
    }
    if (verifyingId === record.id) {
      setExpirySeconds(600);
      setOtpInput('');
      setIsRejectingMode(false);
      setFeedback({
        success: true,
        isInfo: true,
        message: 'Fresh OTP generated. Timer reset to 10:00.',
      });
    }
  };

  const handleRejectPurchase = async (record, reason) => {
    if (!record) return;
    const res = await rejectOtpConfirmation(
      record.id,
      reason.trim() || 'Purchase declined by customer'
    );
    if (res && res.success) {
      setOverrideDemoOtp((curr) => {
        if (!curr[record.id]) return curr;
        const next = { ...curr };
        delete next[record.id];
        return next;
      });
      setVerifyingId(null);
      setIsRejectingMode(false);
      setRejectReason('');
      setFeedback(null);
    }
  };

  const handleResetFilters = () => {
    setActiveTab('All');
    setCardStatusFilter('All');
    setSearchQuery('');
    setOtpStatusFilter('All');
    setNotificationRecord(null);
    pagination.goToPage(1);
  };

  const handleCardFilter = (filter, tab) => {
    setCardStatusFilter(filter);
    setActiveTab(tab);
    setSearchQuery('');
    setOtpStatusFilter('All');
    pagination.goToPage(1);
    otpListRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  const filterConfig = [
    {
      key: 'otpStatus',
      label: 'OTP Status',
      value: otpStatusFilter,
      onChange: (val) => {
        setOtpStatusFilter(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All OTP Status', value: 'All' },
        { label: 'Pending', value: 'Pending' },
        { label: 'Verified', value: 'Verified' },
        { label: 'Confirmed', value: 'Confirmed' },
        { label: 'Not Required', value: 'Not Required' },
        { label: 'Cancelled', value: 'Cancelled' },
        { label: 'Expired', value: 'Expired' },
        { label: 'Failed', value: 'Failed' },
        { label: 'Rejected', value: 'Rejected' },
      ],
    },
  ];

  const formatCompactQuantity = (rawQty) => {
    const text = String(rawQty || '').trim();
    if (!text) return '—';
    return text
      .replace(/\s*Kilograms?\s*\(kg\)/i, ' Kg')
      .replace(/\s*Quintals?\s*\(qtl\)/i, ' Quintal')
      .replace(/\s*Tonnes?\s*\(ton\)/i, ' Ton')
      .replace(/\s*Grams?\s*\(g\)/i, ' g')
      .replace(/\s*Lit(?:re|er)s?\s*\(l\)/i, ' L')
      .replace(/\s*Pieces?\s*\(pcs\)/i, ' Pcs');
  };

  const columns = [
    {
      key: 'displayOrderId',
      label: 'Order ID',
      align: 'center',
      widthClass: 'w-[11%]',
      sortable: true,
      render: (row) => (
        <div className="flex items-center justify-center">
          <CompactOrderId
            value={row.displayOrderId || row.orderId || row.transactionId}
            className="font-bold text-[#0F766E]"
          />
        </div>
      ),
    },
    {
      key: 'product',
      label: 'Product',
      align: 'center',
      widthClass: 'w-[15%]',
      sortable: true,
      render: (row) => <span className="font-medium text-[#0F172A]">{row.product}</span>,
    },
    {
      key: 'quantity',
      label: 'Quantity',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="font-semibold whitespace-nowrap">
          {formatCompactQuantity(row.quantity)}
        </span>
      ),
    },
    {
      key: 'unitPrice',
      label: 'Unit Price',
      align: 'center',
      widthClass: 'w-[9%]',
      sortable: true,
      render: (row) => (
        <span className="whitespace-nowrap tabular-nums">
          {formatCurrency(row.unitPrice)}
        </span>
      ),
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'center',
      widthClass: 'w-[10%]',
      sortable: true,
      render: (row) => (
        <span className="font-bold text-[#0F766E] whitespace-nowrap tabular-nums">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'requestDate',
      label: 'Request Date',
      align: 'center',
      widthClass: 'w-[12%]',
      render: (row) => {
        const raw = String(row.requestDate || '').trim();
        const [datePart, ...timeParts] = raw.split(/\s+/);
        const timePart = timeParts.join(' ');
        return (
          <div className="flex flex-col items-center justify-center gap-0.5 text-xs text-[#64748B]">
            <span>{datePart || '—'}</span>
            {timePart && <span className="text-[11px] opacity-85">{timePart}</span>}
          </div>
        );
      },
    },
    {
      key: 'otpStatus',
      label: 'OTP Status',
      align: 'center',
      widthClass: 'w-[10%]',
      render: (row) => <CustomerStatusBadge status={row.otpStatus} size="xs" />,
    },
    {
      key: 'actions',
      label: 'Actions',
      align: 'center',
      widthClass: 'w-[24%]',
      render: (row) => {
        const isPendingOrRetryable = [
          'Pending',
          'Sent',
          'Expired',
          'Failed',
        ].includes(row.otpStatus);

        return (
          <div className="flex items-center justify-center gap-1.5 whitespace-nowrap">
            {isPendingOrRetryable && (
              <>
                <button
                  type="button"
                  onClick={() => openVerifyModal(row, false)}
                  className="inline-flex items-center justify-center gap-1 h-7 px-2.5 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shrink-0"
                >
                  <KeyRound className="w-3.5 h-3.5 shrink-0" />
                  <span>Enter OTP</span>
                </button>
                <button
                  type="button"
                  onClick={() => openVerifyModal(row, true)}
                  title="Reject Purchase"
                  aria-label={`Reject ${row.transactionId}`}
                  className="inline-flex items-center justify-center h-7 w-7 rounded-lg border border-red-200 text-[#DC2626] hover:bg-[#FEE2E2] transition-colors cursor-pointer shrink-0"
                >
                  <XCircle className="w-3.5 h-3.5" />
                </button>
              </>
            )}
            <button
              type="button"
              onClick={() => setDetailsId(row.id)}
              className="inline-flex items-center justify-center gap-1 h-7 px-2.5 text-xs font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer shrink-0"
            >
              <Eye className="w-3.5 h-3.5 shrink-0" />
              <span>View Details</span>
            </button>
          </div>
        );
      },
    },
  ];

  const isCompletedModal = verifyingRecord?.otpStatus === 'Confirmed';

  return (
    <div className="space-y-4">
      <CustomerPageHeader
        title="OTP Confirmations"
        subtitle="One OTP per complete customer order across Farmer, Middleman, and Vendor items. Only the receiving customer may authorize or decline pending orders."
        icon={ShieldCheck}
        badge={`${stats.pending} Pending`}
      />

      {/* KPI Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        <CustomerStatCard
          title="Total OTP Requests"
          value={stats.total}
          description="All customer OTP requests"
          icon={ShieldCheck}
          onClick={() => handleCardFilter('All', 'All')}
        />
        <CustomerStatCard
          title="Pending Confirmation"
          value={stats.pending}
          description="Awaiting customer OTP entry"
          icon={Clock}
          onClick={() => handleCardFilter('Pending', 'Pending')}
        />
        <CustomerStatCard
          title="Confirmed Purchases"
          value={stats.confirmed}
          description="Verified & synced to history"
          icon={CheckCircle2}
          onClick={() => handleCardFilter('Verified', 'Confirmed')}
        />
        <CustomerStatCard
          title="Expired / Failed / Rejected"
          value={stats.failedOrOther}
          description="Requires resend or closed"
          icon={AlertTriangle}
          onClick={() => handleCardFilter('Closed', 'Action Needed')}
        />
      </div>

      {/* Quick Filter Tabs */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-2 flex flex-wrap items-center gap-2 shadow-xs">
        {[
          { id: 'All', label: 'All Requests', count: confirmations.length },
          { id: 'Pending', label: 'Pending OTP', count: stats.pending },
          { id: 'Confirmed', label: 'Confirmed', count: stats.confirmed },
          { id: 'Action Needed', label: 'Action / Resend', count: stats.pending + confirmations.filter((c) => c.otpStatus === 'Expired' || c.otpStatus === 'Failed').length },
        ].map((tab) => {
          const active = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => {
                setCardStatusFilter('All');
                setActiveTab(tab.id);
                pagination.goToPage(1);
              }}
              className={`inline-flex items-center gap-2 px-4 py-2 rounded-lg text-xs font-bold transition-colors cursor-pointer ${
                active
                  ? 'bg-[#0F766E] text-white shadow-xs'
                  : 'text-[#64748B] hover:bg-[#CCFBF1]/50 hover:text-[#0F766E]'
              }`}
            >
              <span>{tab.label}</span>
              <span
                className={`px-2 py-0.5 rounded-full text-[10px] ${
                  active ? 'bg-white/20 text-white' : 'bg-[#F8FAFC] text-[#0F172A]'
                }`}
              >
                {tab.count}
              </span>
            </button>
          );
        })}
      </div>

      {/* Compact Search & Filters Toolbar */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-2.5 flex flex-wrap items-center justify-between gap-2 shadow-xs">
        <div className="flex-1 min-w-[180px] max-w-sm">
          <CustomerSearch
            value={searchQuery}
            onChange={(val) => {
              setSearchQuery(val);
              pagination.goToPage(1);
            }}
            placeholder="Search orders..."
          />
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <select
            aria-label="OTP Status"
            value={otpStatusFilter}
            onChange={(e) => {
              setCardStatusFilter('All');
              setOtpStatusFilter(e.target.value);
              pagination.goToPage(1);
            }}
            className="h-9 px-2.5 text-xs font-medium bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
          >
            {(filterConfig[0]?.options || []).map((opt) => (
              <option key={opt.value} value={opt.value}>
                {opt.label}
              </option>
            ))}
          </select>

          <button
            type="button"
            onClick={handleResetFilters}
            className="h-9 px-3 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] hover:border-[#0F766E] hover:text-[#0F766E] transition-colors cursor-pointer"
          >
            Reset
          </button>

          <span className="h-9 inline-flex items-center px-2.5 rounded-lg text-[11px] font-semibold bg-[#CCFBF1]/60 text-[#0F766E] whitespace-nowrap">
            {filteredConfirmations.length} Records
          </span>
        </div>
      </div>

      {/* Table */}
      <div ref={otpListRef} className="bg-white border border-[#E2E8F0] rounded-xl overflow-hidden shadow-xs">
        <CustomerOrderTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
          tableClassName="table-fixed min-w-[1040px]"
          enablePagination={false}
          emptyTitle="No OTP Confirmations Found"
          emptyDescription="No confirmation records matched your selected tab or filter criteria."
          emptyIcon={ShieldCheck}
          onResetFilters={handleResetFilters}
        />
        <CustomerPagination {...pagination} pageSizeOptions={[5, 8, 15, 25]} />
      </div>

      {/* ENTER OTP / CONFIRM OR REJECT MODAL */}
      <CustomerModal
        isOpen={Boolean(verifyingRecord)}
        onClose={() => {
          setVerifyingId(null);
          setOtpInput('');
          setFeedback(null);
          setIsRejectingMode(false);
        }}
        title={`Verify OTP – ${verifyingRecord?.displayOrderId || verifyingRecord?.orderId || verifyingRecord?.transactionId || ''}`}
        subtitle={
          verifyingRecord
            ? `Order: ${verifyingRecord.displayOrderId || verifyingRecord.orderId || verifyingRecord.transactionId} • Seller(s): ${verifyingRecord.sellerSummary || verifyingRecord.sellerName || 'Verified Seller'} • Customer: ${profile.customerId}`
            : ''
        }
        size="md"
      >
        {verifyingRecord && (
          <form onSubmit={handleConfirmPurchase} className="space-y-4 text-xs">
            {/* Transaction Summary & Countdown */}
            <div className="p-4 rounded-xl bg-[#CCFBF1]/35 border border-[#14B8A6]/40 space-y-2.5">
              <div className="flex items-center justify-between">
                <span className="font-bold text-[#0F766E] uppercase">
                  {verifyingRecord.product}
                </span>
                <CustomerStatusBadge status={verifyingRecord.otpStatus} size="xs" />
              </div>

              <div className="grid grid-cols-2 gap-2 pt-1">
                <div>
                  <span className="text-[#64748B] block">Quantity & Unit Price</span>
                  <span className="font-semibold text-[#0F172A]">
                    {verifyingRecord.quantity} @ {formatCurrency(verifyingRecord.unitPrice)}
                  </span>
                </div>
                <div>
                  <span className="text-[#64748B] block">Total Amount</span>
                  <span className="font-bold text-[#0F766E]">
                    {formatCurrency(verifyingRecord.totalAmount)}
                  </span>
                </div>
                <div>
                  <span className="text-[#64748B] block">Attempts Used</span>
                  <span className="font-semibold text-[#0F172A]">
                    {verifyingRecord.attemptsUsed || 0} / {verifyingRecord.maxAttempts || 3}
                  </span>
                </div>
                <div>
                  <span className="text-[#64748B] block">OTP Expiry Countdown</span>
                  <span
                    className={`font-mono font-bold ${
                      expirySeconds <= 30 && expirySeconds > 0
                        ? 'text-[#DC2626]'
                        : 'text-[#0F766E]'
                    }`}
                  >
                    {['Confirmed', 'Verified', 'Not Required', 'Bypassed'].includes(verifyingRecord.otpStatus)
                      ? verifyingRecord.otpStatus
                      : verifyingRecord.otpStatus === 'Expired'
                      ? '00:00 (Expired)'
                      : formatCountdown(expirySeconds)}
                  </span>
                </div>
              </div>

              {isOtpActive(verifyingRecord, expirySeconds) && (
                  (overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode) ? (
                  <div className="pt-2 border-t border-[#14B8A6]/25 flex items-center justify-between">
                    <span className="text-[#64748B] font-medium text-xs">
                      Development OTP:
                    </span>
                    <span className="px-2.5 py-0.5 rounded-md bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 font-mono text-xs font-bold tracking-wider">
                      {overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode}
                    </span>
                  </div>
                  ) : (
                    <p className="pt-2 border-t border-[#14B8A6]/25 text-xs text-[#64748B]">
                      Enter the 6-digit OTP from your backend confirmation or click Resend OTP for a fresh code.
                    </p>
                  )
                )}
            </div>

            {!isReceivingPartyAuthorized && (
              <div className="p-3 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-[#DC2626] font-semibold">
                Only the receiving party ({verifyingRecord.receivingPartyId}) may confirm or reject this transaction.
              </div>
            )}

            {isCompletedModal ? (
              <div className="p-4 rounded-xl bg-[#DCFCE7] border border-[#16A34A]/30 text-[#0F172A] space-y-2">
                <div className="flex items-center gap-2 font-bold text-sm text-[#15803D]">
                  <CheckCircle2 className="w-5 h-5 text-[#16A34A] shrink-0" />
                  <span>Transaction Confirmed Successfully!</span>
                </div>
                <p className="font-medium text-[#0F172A]">
                  Your payment is expected to be credited within 3 working days.
                </p>
                <p className="text-[11px] text-[#64748B]">
                  Linked order {verifyingRecord.orderId || verifyingRecord.transactionId} and Purchase History have been updated.
                </p>
                <div className="flex justify-end pt-2">
                  <button
                    type="button"
                    onClick={() => setVerifyingId(null)}
                    className="px-4 py-2 rounded-xl bg-[#0F766E] text-white font-bold hover:bg-[#115E59] cursor-pointer"
                  >
                    Done
                  </button>
                </div>
              </div>
            ) : ['Rejected', 'Cancelled'].includes(verifyingRecord.otpStatus) ? (
              <div className="p-4 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-[#DC2626] space-y-2">
                <p className="font-bold">Purchase Rejected</p>
                <p>{verifyingRecord.rejectionReason || 'Verification declined by customer.'}</p>
              </div>
            ) : !isRejectingMode ? (
              <div className="space-y-3">
                <div>
                  <div className="flex items-center justify-between mb-1.5">
                    <label
                      htmlFor="customer-otp-code-input"
                      className="block text-xs font-bold text-[#0F172A]"
                    >
                      Enter 6-Digit OTP to Confirm Purchase
                    </label>
                  </div>
                  <div className="flex flex-col sm:flex-row gap-2">
                    <input
                      id="customer-otp-code-input"
                      type="text"
                      inputMode="numeric"
                      maxLength={6}
                      value={otpInput}
                      onChange={(e) =>
                        setOtpInput(e.target.value.replace(/\D/g, '').slice(0, 6))
                      }
                      placeholder="Enter 6-digit OTP"
                      disabled={
                        !isReceivingPartyAuthorized ||
                        verifyingRecord.otpStatus === 'Expired' ||
                        verifyingRecord.otpStatus === 'Failed'
                      }
                      className="flex-1 px-3 py-2 text-sm font-mono font-bold tracking-[0.25em] rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E] disabled:bg-slate-100"
                    />
                    {isOtpActive(verifyingRecord, expirySeconds) &&
                      (overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode) && (
                      <button
                        type="button"
                        disabled={!isReceivingPartyAuthorized}
                        onClick={() => setOtpInput(overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode)}
                        className="px-3 py-2 text-xs font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] hover:bg-[#14B8A6] hover:text-white disabled:opacity-40 transition-colors cursor-pointer"
                      >
                        Auto-Fill Code
                      </button>
                    )}
                  </div>
                </div>

                {feedback && !feedback.success && (
                  <div className="p-3 rounded-lg bg-[#FEE2E2] border border-[#DC2626]/20 text-[#DC2626] font-semibold">
                    {feedback.message}
                  </div>
                )}

                {feedback && feedback.isInfo && (
                  <div className="p-3 rounded-lg bg-[#CCFBF1]/50 border border-[#14B8A6]/30 text-[#0F766E] font-semibold">
                    {feedback.message}
                  </div>
                )}

                <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-[#E2E8F0]">
                  <div className="flex items-center gap-3">
                    <button
                      type="button"
                      disabled={resendCooldown > 0}
                      onClick={() => handleResendOtp(verifyingRecord)}
                      className="inline-flex items-center gap-1.5 text-xs font-bold text-[#0F766E] hover:underline disabled:opacity-50 disabled:no-underline cursor-pointer"
                    >
                      <RefreshCw className="w-3.5 h-3.5" />
                      <span>
                        {resendCooldown > 0
                          ? `Resend OTP (${resendCooldown}s)`
                          : 'Resend OTP'}
                      </span>
                    </button>

                    <button
                      type="button"
                      disabled={!isReceivingPartyAuthorized}
                      onClick={() => setIsRejectingMode(true)}
                      className="inline-flex items-center gap-1 text-xs font-bold text-[#DC2626] hover:underline cursor-pointer"
                    >
                      <XCircle className="w-3.5 h-3.5" />
                      <span>Reject Purchase</span>
                    </button>
                  </div>

                  <div className="flex items-center gap-2 ml-auto">
                    <button
                      type="button"
                      onClick={() => setVerifyingId(null)}
                      className="px-3.5 py-2 text-xs font-semibold rounded-xl border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
                    >
                      Cancel
                    </button>
                    <button
                      type="submit"
                      disabled={
                        !isReceivingPartyAuthorized ||
                        verifyingRecord.otpStatus === 'Expired' ||
                        verifyingRecord.otpStatus === 'Failed' ||
                        otpInput.length !== 6
                      }
                      className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-45 cursor-pointer"
                    >
                      <KeyRound className="w-3.5 h-3.5" />
                      <span>Confirm Purchase</span>
                    </button>
                  </div>
                </div>
              </div>
            ) : (
              <div className="p-4 rounded-xl bg-[#FEE2E2]/60 border border-[#DC2626]/20 space-y-3">
                <span className="font-bold text-[#DC2626] block">
                  Reject Purchase Confirmation ({verifyingRecord.transactionId})
                </span>
                <input
                  type="text"
                  value={rejectReason}
                  onChange={(e) => setRejectReason(e.target.value)}
                  placeholder="Enter reason (e.g., quality discrepancy, rate mismatch)..."
                  className="w-full px-3 py-2 rounded-lg border border-red-300 bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#DC2626]/30"
                />
                <div className="flex justify-end gap-2">
                  <button
                    type="button"
                    onClick={() => setIsRejectingMode(false)}
                    className="px-3 py-1.5 rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] font-semibold cursor-pointer"
                  >
                    Back
                  </button>
                  <button
                    type="button"
                    onClick={() => handleRejectPurchase(verifyingRecord, rejectReason)}
                    className="px-3.5 py-1.5 rounded-lg bg-[#DC2626] text-white font-bold hover:bg-red-700 cursor-pointer"
                  >
                    Confirm Rejection
                  </button>
                </div>
              </div>
            )}
          </form>
        )}
      </CustomerModal>

      {/* TRANSACTION DETAILS & ATTEMPT AUDIT LOG MODAL */}
      <CustomerModal
        isOpen={Boolean(detailsRecord)}
        onClose={() => setDetailsId(null)}
        title={`Confirmation Audit & Details – ${detailsRecord?.transactionId || ''}`}
        subtitle={
          detailsRecord
            ? `Order: ${detailsRecord.orderId} | Transaction: ${detailsRecord.transactionId}`
            : ''
        }
        size="lg"
        footer={
          <button
            type="button"
            onClick={() => setDetailsId(null)}
            className="px-4 py-2 text-xs font-semibold rounded-xl border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
          >
            Close
          </button>
        }
      >
        {detailsRecord && (
          <div className="space-y-4 text-xs">
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-3 p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
              <div>
                <span className="text-[#64748B] block">Transaction ID</span>
                <span className="font-bold text-[#0F766E]">
                  {detailsRecord.transactionId}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Order Reference</span>
                <span className="font-semibold text-[#0F172A]">
                  {detailsRecord.displayOrderId || detailsRecord.orderId || '—'}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Product &amp; Quantity</span>
                <span className="font-semibold text-[#0F172A]">
                  {detailsRecord.product} ({detailsRecord.quantity})
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Unit Price</span>
                <span className="font-semibold">
                  {formatCurrency(detailsRecord.unitPrice)}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Total Amount</span>
                <span className="font-bold text-[#0F766E]">
                  {formatCurrency(detailsRecord.totalAmount)}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Request Date</span>
                <span className="font-medium">{detailsRecord.requestDate}</span>
              </div>
              <div>
                <span className="text-[#64748B] block">Receiving Customer ID</span>
                <span className="font-mono font-bold text-[#0F172A]">
                  {detailsRecord.receivingPartyId}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">OTP Status</span>
                <div className="mt-0.5">
                  <CustomerStatusBadge status={detailsRecord.otpStatus} size="xs" />
                </div>
              </div>
            </div>

            {detailsRecord.otpStatus === 'Confirmed' && (
              <div className="p-3.5 rounded-xl bg-[#DCFCE7] border border-[#16A34A]/30 text-[#15803D] space-y-1">
                <p className="font-bold">Transaction Confirmed Successfully!</p>
                <p className="text-[#0F172A]">
                  Your payment is expected to be credited within 3 working days.
                </p>
              </div>
            )}

            <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-2.5">
              <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
                <History className="w-4 h-4 text-[#0F766E]" />
                OTP Attempt Log ({detailsRecord.attemptsUsed || 0} /{' '}
                {detailsRecord.maxAttempts || 3} Attempts)
              </h4>
              <div className="space-y-2">
                {(detailsRecord.attemptHistory || []).map((log, i) => (
                  <div
                    key={`${log.status}-${i}`}
                    className="flex flex-col sm:flex-row sm:items-center justify-between gap-1 py-2 border-b last:border-b-0 border-[#E2E8F0]"
                  >
                    <div className="flex items-center gap-2">
                      <CustomerStatusBadge status={log.status} size="xs" />
                      <span className="font-medium text-[#0F172A]">{log.note}</span>
                    </div>
                    <span className="font-mono text-[11px] text-[#64748B]">
                      {log.timestamp}
                    </span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        )}
      </CustomerModal>
    </div>
  );
}

export default OTPConfirmations;

