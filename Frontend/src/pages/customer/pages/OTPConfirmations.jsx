import { useState, useMemo, useEffect } from 'react';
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
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerFilters from '../components/CustomerFilters';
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
    const confirmed = confirmations.filter(
      (c) => c.otpStatus === 'Confirmed' || c.otpStatus === 'Verified'
    ).length;
    const failedOrOther = confirmations.filter((c) =>
      ['Failed', 'Expired', 'Rejected'].includes(c.otpStatus)
    ).length;
    return { total, pending, confirmed, failedOrOther };
  }, [confirmations]);

  const filteredConfirmations = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    return confirmations.filter((c) => {
      if (activeTab === 'Pending' && !['Pending', 'Sent'].includes(c.otpStatus)) {
        return false;
      }
      if (activeTab === 'Confirmed' && c.otpStatus !== 'Confirmed') {
        return false;
      }
      if (
        activeTab === 'Action Needed' &&
        !['Pending', 'Sent', 'Expired', 'Failed'].includes(c.otpStatus)
      ) {
        return false;
      }
      if (otpStatusFilter !== 'All' && c.otpStatus !== otpStatusFilter) {
        return false;
      }
      if (q) {
        const hit = [
          c.id,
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
  }, [confirmations, activeTab, otpStatusFilter, debouncedSearch]);

  const pagination = usePagination(filteredConfirmations, 8);

  const openVerifyModal = (record, rejectDirectly = false) => {
    setVerifyingId(record.id);
    setOtpInput('');
    setExpirySeconds(
      record.otpStatus === 'Expired'
        ? 0
        : Math.max(30, Number(record.expirySecondsRemaining) || 240)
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
        message: newCode
          ? `Fresh Master OTP issued (${newCode}). Timer reset to 10:00.`
          : 'Fresh Master OTP generated by server. Timer reset to 10:00.',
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
    setSearchQuery('');
    setOtpStatusFilter('All');
    pagination.goToPage(1);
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
        { label: 'Confirmed', value: 'Confirmed' },
        { label: 'Expired', value: 'Expired' },
        { label: 'Failed', value: 'Failed' },
        { label: 'Rejected', value: 'Rejected' },
      ],
    },
  ];

  const columns = [
    {
      key: 'transactionId',
      label: 'Transaction ID',
      sortable: true,
      render: (row) => (
        <div>
          <span className="font-bold text-brand-primary block">{row.transactionId}</span>
          <span className="text-[11px] font-mono text-brand-muted">
            {row.orderId || row.id}
          </span>
        </div>
      ),
    },
    {
      key: 'product',
      label: 'Product',
      sortable: true,
      render: (row) => <span className="font-medium text-brand-text">{row.product}</span>,
    },
    {
      key: 'quantity',
      label: 'Quantity',
      render: (row) => <span className="font-semibold">{row.quantity}</span>,
    },
    {
      key: 'unitPrice',
      label: 'Unit Price',
      align: 'right',
      sortable: true,
      render: (row) => <span>{formatCurrency(row.unitPrice)}</span>,
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'right',
      sortable: true,
      render: (row) => (
        <span className="font-bold text-brand-primary">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'requestDate',
      label: 'Request Date',
      render: (row) => <span className="text-xs text-brand-muted">{row.requestDate}</span>,
    },
    {
      key: 'otpStatus',
      label: 'OTP Status',
      render: (row) => {
        const active = isOtpActive(row);
        const displayOtp = active
          ? overrideDemoOtp[row.id] || row.activeOtpCode || row.demoOtpCode
          : '';
        return (
          <div className="space-y-1">
            <CustomerStatusBadge status={row.otpStatus} size="xs" />
            {active && displayOtp && (
              <span className="block text-[10px] font-mono font-bold text-brand-primary">
                Master OTP: {displayOtp}
              </span>
            )}
          </div>
        );
      },
    },
    {
      key: 'actions',
      label: 'Actions',
      align: 'right',
      render: (row) => {
        const isPendingOrRetryable = [
          'Pending',
          'Sent',
          'Expired',
          'Failed',
        ].includes(row.otpStatus);

        return (
          <div className="inline-flex items-center justify-end gap-1.5 whitespace-nowrap">
            {isPendingOrRetryable && (
              <>
                <button
                  type="button"
                  onClick={() => openVerifyModal(row, false)}
                  className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-primary-dark transition-colors cursor-pointer"
                >
                  <KeyRound className="w-3.5 h-3.5" />
                  <span>Enter OTP</span>
                </button>
                <button
                  type="button"
                  onClick={() => openVerifyModal(row, true)}
                  title="Reject Purchase"
                  aria-label={`Reject ${row.transactionId}`}
                  className="p-1.5 rounded-lg border border-red-200 text-brand-error hover:bg-brand-error-light transition-colors cursor-pointer"
                >
                  <XCircle className="w-3.5 h-3.5" />
                </button>
              </>
            )}
            <button
              type="button"
              onClick={() => setDetailsId(row.id)}
              className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-semibold rounded-lg bg-brand-light text-brand-primary hover:bg-brand-primary hover:text-white transition-colors cursor-pointer"
            >
              <Eye className="w-3.5 h-3.5" />
              <span>View Details</span>
            </button>
          </div>
        );
      },
    },
  ];

  const isCompletedModal = verifyingRecord?.otpStatus === 'Confirmed';

  return (
    <div className="space-y-6">
      <CustomerPageHeader
        title="Master OTP Confirmations"
        subtitle="One Master OTP per complete customer order across Farmer, Middleman, and Vendor items. Only the receiving customer may authorize or decline pending orders."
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
        />
        <CustomerStatCard
          title="Pending Confirmation"
          value={stats.pending}
          description="Awaiting customer OTP entry"
          icon={Clock}
        />
        <CustomerStatCard
          title="Confirmed Purchases"
          value={stats.confirmed}
          description="Verified & synced to history"
          icon={CheckCircle2}
        />
        <CustomerStatCard
          title="Expired / Failed / Rejected"
          value={stats.failedOrOther}
          description="Requires resend or closed"
          icon={AlertTriangle}
        />
      </div>

      {/* Quick Filter Tabs */}
      <div className="bg-white border border-brand-border rounded-xl p-2 flex flex-wrap items-center gap-2 shadow-xs">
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
                setActiveTab(tab.id);
                pagination.goToPage(1);
              }}
              className={`inline-flex items-center gap-2 px-4 py-2 rounded-lg text-xs font-bold transition-colors cursor-pointer ${
                active
                  ? 'bg-brand-primary text-white shadow-xs'
                  : 'text-brand-muted hover:bg-brand-light/50 hover:text-brand-primary'
              }`}
            >
              <span>{tab.label}</span>
              <span
                className={`px-2 py-0.5 rounded-full text-[10px] ${
                  active ? 'bg-white/20 text-white' : 'bg-brand-background text-brand-text'
                }`}
              >
                {tab.count}
              </span>
            </button>
          );
        })}
      </div>

      {/* Search & Filters */}
      <div className="bg-white border border-brand-border rounded-xl p-4 space-y-4 shadow-xs">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-3">
          <div className="w-full md:w-96">
            <CustomerSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search Transaction ID, Order ID, or Product..."
            />
          </div>
          <div className="text-xs text-brand-muted">
            Showing <strong>{filteredConfirmations.length}</strong> confirmation records
          </div>
        </div>

        <CustomerFilters
          filters={filterConfig}
          hasExtraActive={Boolean(searchQuery.trim() || activeTab !== 'All')}
          onReset={handleResetFilters}
        />
      </div>

      {/* Table */}
      <div className="bg-white border border-brand-border rounded-xl overflow-hidden shadow-xs">
        <CustomerOrderTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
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
          setFeedback(null);
          setIsRejectingMode(false);
        }}
        title={`Verify Master OTP – ${verifyingRecord?.orderId || verifyingRecord?.transactionId || ''}`}
        subtitle={
          verifyingRecord
            ? `Order: ${verifyingRecord.orderId || verifyingRecord.transactionId} • Seller(s): ${verifyingRecord.sellerSummary || verifyingRecord.sellerName || 'Verified Seller'} • Customer: ${profile.customerId}`
            : ''
        }
        size="md"
      >
        {verifyingRecord && (
          <form onSubmit={handleConfirmPurchase} className="space-y-4 text-xs">
            {/* Transaction Summary & Countdown */}
            <div className="p-4 rounded-xl bg-brand-light/35 border border-brand-secondary/40 space-y-2.5">
              <div className="flex items-center justify-between">
                <span className="font-bold text-brand-primary uppercase">
                  {verifyingRecord.product}
                </span>
                <CustomerStatusBadge status={verifyingRecord.otpStatus} size="xs" />
              </div>

              <div className="grid grid-cols-2 gap-2 pt-1">
                <div>
                  <span className="text-brand-muted block">Quantity & Unit Price</span>
                  <span className="font-semibold text-brand-text">
                    {verifyingRecord.quantity} @ {formatCurrency(verifyingRecord.unitPrice)}
                  </span>
                </div>
                <div>
                  <span className="text-brand-muted block">Total Amount</span>
                  <span className="font-bold text-brand-primary">
                    {formatCurrency(verifyingRecord.totalAmount)}
                  </span>
                </div>
                <div>
                  <span className="text-brand-muted block">Attempts Used</span>
                  <span className="font-semibold text-brand-text">
                    {verifyingRecord.attemptsUsed || 0} / {verifyingRecord.maxAttempts || 3}
                  </span>
                </div>
                <div>
                  <span className="text-brand-muted block">OTP Expiry Countdown</span>
                  <span
                    className={`font-mono font-bold ${
                      expirySeconds <= 30 && expirySeconds > 0
                        ? 'text-brand-error'
                        : 'text-brand-primary'
                    }`}
                  >
                    {verifyingRecord.otpStatus === 'Confirmed'
                      ? 'Verified'
                      : verifyingRecord.otpStatus === 'Expired'
                      ? '00:00 (Expired)'
                      : formatCountdown(expirySeconds)}
                  </span>
                </div>
              </div>

              {isOtpActive(verifyingRecord, expirySeconds) && (
                  (overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode) ? (
                  <div className="pt-2 border-t border-brand-secondary/25 flex items-center justify-between">
                    <span className="text-brand-muted font-medium text-xs">
                      Active Master OTP:
                    </span>
                    <span className="px-2.5 py-0.5 rounded-md bg-brand-light text-brand-primary border border-brand-secondary/30 font-mono text-xs font-bold tracking-wider">
                      {overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode}
                    </span>
                  </div>
                  ) : (
                    <p className="pt-2 border-t border-brand-secondary/25 text-xs text-brand-muted">
                      Enter the 6-digit Master OTP from your backend confirmation or click Resend OTP for a fresh code.
                    </p>
                  )
                )}
            </div>

            {!isReceivingPartyAuthorized && (
              <div className="p-3 rounded-xl bg-brand-error-light border border-brand-error/20 text-brand-error font-semibold">
                Only the receiving party ({verifyingRecord.receivingPartyId}) may confirm or reject this transaction.
              </div>
            )}

            {isCompletedModal ? (
              <div className="p-4 rounded-xl bg-brand-success-light border border-brand-success/30 text-brand-text space-y-2">
                <div className="flex items-center gap-2 font-bold text-sm text-[#15803D]">
                  <CheckCircle2 className="w-5 h-5 text-brand-success shrink-0" />
                  <span>Transaction Confirmed Successfully!</span>
                </div>
                <p className="font-medium text-brand-text">
                  Your payment is expected to be credited within 3 working days.
                </p>
                <p className="text-[11px] text-brand-muted">
                  Linked order {verifyingRecord.orderId || verifyingRecord.transactionId} and Purchase History have been updated.
                </p>
                <div className="flex justify-end pt-2">
                  <button
                    type="button"
                    onClick={() => setVerifyingId(null)}
                    className="px-4 py-2 rounded-xl bg-brand-primary text-white font-bold hover:bg-brand-primary-dark cursor-pointer"
                  >
                    Done
                  </button>
                </div>
              </div>
            ) : verifyingRecord.otpStatus === 'Rejected' ? (
              <div className="p-4 rounded-xl bg-brand-error-light border border-brand-error/20 text-brand-error space-y-2">
                <p className="font-bold">Purchase Rejected</p>
                <p>{verifyingRecord.rejectionReason || 'Verification declined by customer.'}</p>
              </div>
            ) : !isRejectingMode ? (
              <div className="space-y-3">
                <div>
                  <div className="flex items-center justify-between mb-1.5">
                    <label
                      htmlFor="customer-otp-code-input"
                      className="block text-xs font-bold text-brand-text"
                    >
                      Enter 6-Digit OTP to Confirm Purchase
                    </label>
                    {isOtpActive(verifyingRecord, expirySeconds) &&
                      (overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode) && (
                      <span className="text-xs font-semibold text-brand-primary bg-brand-light px-2 py-0.5 rounded border border-brand-secondary/30">
                        Master OTP: <span className="font-mono font-bold tracking-wider">{overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode}</span>
                      </span>
                    )}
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
                      className="flex-1 px-3 py-2 text-sm font-mono font-bold tracking-[0.25em] rounded-lg border border-brand-border bg-white text-brand-text focus:outline-none focus:ring-2 focus:ring-brand-primary disabled:bg-slate-100"
                    />
                    {isOtpActive(verifyingRecord, expirySeconds) &&
                      (overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode) && (
                      <button
                        type="button"
                        disabled={!isReceivingPartyAuthorized}
                        onClick={() => setOtpInput(overrideDemoOtp[verifyingRecord.id] || verifyingRecord.activeOtpCode || verifyingRecord.demoOtpCode)}
                        className="px-3 py-2 text-xs font-semibold rounded-lg bg-brand-light text-brand-primary hover:bg-brand-secondary hover:text-white disabled:opacity-40 transition-colors cursor-pointer"
                      >
                        Auto-Fill Code
                      </button>
                    )}
                  </div>
                </div>

                {feedback && !feedback.success && (
                  <div className="p-3 rounded-lg bg-brand-error-light border border-brand-error/20 text-brand-error font-semibold">
                    {feedback.message}
                  </div>
                )}

                {feedback && feedback.isInfo && (
                  <div className="p-3 rounded-lg bg-brand-light/50 border border-brand-secondary/30 text-brand-primary font-semibold">
                    {feedback.message}
                  </div>
                )}

                <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-brand-border">
                  <div className="flex items-center gap-3">
                    <button
                      type="button"
                      disabled={resendCooldown > 0}
                      onClick={() => handleResendOtp(verifyingRecord)}
                      className="inline-flex items-center gap-1.5 text-xs font-bold text-brand-primary hover:underline disabled:opacity-50 disabled:no-underline cursor-pointer"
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
                      className="inline-flex items-center gap-1 text-xs font-bold text-brand-error hover:underline cursor-pointer"
                    >
                      <XCircle className="w-3.5 h-3.5" />
                      <span>Reject Purchase</span>
                    </button>
                  </div>

                  <div className="flex items-center gap-2 ml-auto">
                    <button
                      type="button"
                      onClick={() => setVerifyingId(null)}
                      className="px-3.5 py-2 text-xs font-semibold rounded-xl border border-brand-border bg-white text-brand-text hover:bg-brand-background cursor-pointer"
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
                      className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl bg-brand-primary text-white hover:bg-brand-primary-dark disabled:opacity-45 cursor-pointer"
                    >
                      <KeyRound className="w-3.5 h-3.5" />
                      <span>Confirm Purchase</span>
                    </button>
                  </div>
                </div>
              </div>
            ) : (
              <div className="p-4 rounded-xl bg-brand-error-light/60 border border-brand-error/20 space-y-3">
                <span className="font-bold text-brand-error block">
                  Reject Purchase Confirmation ({verifyingRecord.transactionId})
                </span>
                <input
                  type="text"
                  value={rejectReason}
                  onChange={(e) => setRejectReason(e.target.value)}
                  placeholder="Enter reason (e.g., quality discrepancy, rate mismatch)..."
                  className="w-full px-3 py-2 rounded-lg border border-red-300 bg-white text-brand-text focus:outline-none focus:ring-2 focus:ring-brand-error/30"
                />
                <div className="flex justify-end gap-2">
                  <button
                    type="button"
                    onClick={() => setIsRejectingMode(false)}
                    className="px-3 py-1.5 rounded-lg border border-brand-border bg-white text-brand-text font-semibold cursor-pointer"
                  >
                    Back
                  </button>
                  <button
                    type="button"
                    onClick={() => handleRejectPurchase(verifyingRecord, rejectReason)}
                    className="px-3.5 py-1.5 rounded-lg bg-brand-error text-white font-bold hover:bg-red-700 cursor-pointer"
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
            className="px-4 py-2 text-xs font-semibold rounded-xl border border-brand-border bg-white text-brand-text hover:bg-brand-background cursor-pointer"
          >
            Close
          </button>
        }
      >
        {detailsRecord && (
          <div className="space-y-4 text-xs">
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-3 p-4 rounded-xl bg-brand-background border border-brand-border">
              <div>
                <span className="text-brand-muted block">Transaction ID</span>
                <span className="font-bold text-brand-primary">
                  {detailsRecord.transactionId}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Order Reference</span>
                <span className="font-semibold text-brand-text">
                  {detailsRecord.orderId || '—'}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Product &amp; Quantity</span>
                <span className="font-semibold text-brand-text">
                  {detailsRecord.product} ({detailsRecord.quantity})
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Unit Price</span>
                <span className="font-semibold">
                  {formatCurrency(detailsRecord.unitPrice)}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Total Amount</span>
                <span className="font-bold text-brand-primary">
                  {formatCurrency(detailsRecord.totalAmount)}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Request Date</span>
                <span className="font-medium">{detailsRecord.requestDate}</span>
              </div>
              <div>
                <span className="text-brand-muted block">Receiving Customer ID</span>
                <span className="font-mono font-bold text-brand-text">
                  {detailsRecord.receivingPartyId}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">OTP Status</span>
                <div className="mt-0.5">
                  <CustomerStatusBadge status={detailsRecord.otpStatus} size="xs" />
                </div>
              </div>
            </div>

            {detailsRecord.otpStatus === 'Confirmed' && (
              <div className="p-3.5 rounded-xl bg-brand-success-light border border-brand-success/30 text-[#15803D] space-y-1">
                <p className="font-bold">Transaction Confirmed Successfully!</p>
                <p className="text-brand-text">
                  Your payment is expected to be credited within 3 working days.
                </p>
              </div>
            )}

            <div className="p-4 rounded-xl border border-brand-border bg-white space-y-2.5">
              <h4 className="font-bold text-brand-text flex items-center gap-1.5">
                <History className="w-4 h-4 text-brand-primary" />
                OTP Attempt Log ({detailsRecord.attemptsUsed || 0} /{' '}
                {detailsRecord.maxAttempts || 3} Attempts)
              </h4>
              <div className="space-y-2">
                {(detailsRecord.attemptHistory || []).map((log, i) => (
                  <div
                    key={`${log.status}-${i}`}
                    className="flex flex-col sm:flex-row sm:items-center justify-between gap-1 py-2 border-b last:border-b-0 border-brand-border"
                  >
                    <div className="flex items-center gap-2">
                      <CustomerStatusBadge status={log.status} size="xs" />
                      <span className="font-medium text-brand-text">{log.note}</span>
                    </div>
                    <span className="font-mono text-[11px] text-brand-muted">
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

