import { useState, useEffect, useCallback } from 'react';
import { Printer, X, ArrowRight } from 'lucide-react';
import { useFarmer } from '../context/FarmerContext';
import { formatCurrency, formatDate } from '../utils/farmerHelpers';
import {
  acceptFarmerOrder,
  cancelFarmerOrder,
  updateFarmerOrderStatus,
  getFarmerOrderPayments,
  verifyFarmerOrderPayment,
  rejectFarmerOrderPayment,
} from '../../../services/farmerOrdersService';
import StatusBadge from './StatusBadge';
import MiddlemanOrderTransportTrackingSection from './MiddlemanOrderTransportTrackingSection';
import OrderFulfillmentPipeline from '../../customer/components/OrderFulfillmentPipeline';

const ORDER_STAGES = [
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];

const NEXT_STAGE_MAP = {
  new: { next: 'Confirmed', label: 'Mark as Confirmed' },
  pending: { next: 'Confirmed', label: 'Mark as Confirmed' },
  'pending confirmation': { next: 'Confirmed', label: 'Mark as Confirmed' },
  accepted: { next: 'Processing', label: 'Mark as Processing' },
  confirmed: { next: 'Processing', label: 'Mark as Processing' },
  processing: { next: 'Packed', label: 'Mark as Packed' },
  packed: { next: 'Shipped', label: 'Mark as Shipped' },
  shipped: { next: 'Delivered', label: 'Mark as Delivered' },
  delivered: { next: 'Completed', label: 'Mark as Completed' },
};

function getStageIndex(status) {
  const norm = String(status || '').trim().toLowerCase();
  if (norm === 'pending' || norm === 'pending confirmation') return 0;
  if (norm === 'accepted') return 1;
  const idx = ORDER_STAGES.findIndex((s) => s.toLowerCase() === norm);
  return idx >= 0 ? idx : 0;
}

function TransactionModal({ transaction, onClose }) {
  const { otpRequests, setActiveOtpRequest, refreshSales } = useFarmer();
  const [isActionLoading, setIsActionLoading] = useState(false);
  const [actionError, setActionError] = useState('');
  const [localStatus, setLocalStatus] = useState(
    transaction?.orderStatus || transaction?.transactionStatus || 'New'
  );
  const [paymentData, setPaymentData] = useState(null);
  const [paymentLoading, setPaymentLoading] = useState(false);
  const [paymentError, setPaymentError] = useState('');
  const [paymentSuccess, setPaymentSuccess] = useState('');
  const [paymentApiUnavailable, setPaymentApiUnavailable] = useState(false);
  const [actionAttemptId, setActionAttemptId] = useState(null);
  const [confirmVerifyAttempt, setConfirmVerifyAttempt] = useState(null);
  const [rejectAttempt, setRejectAttempt] = useState(null);
  const [rejectReason, setRejectReason] = useState('');

  const targetOrderId = transaction?.orderId || transaction?.id;

  const fetchOrderPayments = useCallback(async () => {
    if (!targetOrderId) return;
    setPaymentLoading(true);
    setPaymentError('');
    setPaymentApiUnavailable(false);
    try {
      const data = await getFarmerOrderPayments(targetOrderId);
      setPaymentData(data ?? null);
    } catch (err) {
      const status = err?.response?.status;
      if (status === 405 || status === 501) {
        setPaymentApiUnavailable(true);
      } else if (status === 404) {
        setPaymentData(null);
      } else {
        setPaymentError(
          err?.response?.data?.message || err?.message || 'Failed to load payment details.'
        );
      }
    } finally {
      setPaymentLoading(false);
    }
  }, [targetOrderId]);

  useEffect(() => {
    setLocalStatus(transaction?.orderStatus || transaction?.transactionStatus || 'New');
    setActionError('');
    setPaymentSuccess('');
    setConfirmVerifyAttempt(null);
    setRejectAttempt(null);
    setRejectReason('');
    if (targetOrderId) {
      fetchOrderPayments();
    }
  }, [transaction, targetOrderId, fetchOrderPayments]);

  if (!transaction) return null;

  const orderId = transaction.orderId || transaction.id;
  const normalizedStatus = String(localStatus || '').trim().toLowerCase();
  const isCancelledOrRejected = ['cancelled', 'rejected'].includes(normalizedStatus);
  const nextStage = isCancelledOrRejected ? null : NEXT_STAGE_MAP[normalizedStatus] || null;
  const canCancel = ['processing', 'packed'].includes(normalizedStatus);
  const currentStageIdx = getStageIndex(localStatus);

  const linkedOtp = (otpRequests || []).find(
    (o) =>
      (o.transactionId === transaction.id || o.transactionId === transaction.transactionId) &&
      o.otpStatus === 'Pending'
  );

  const runOrderAction = async (nextStatusValue, fn) => {
    if (isActionLoading) return;
    setActionError('');
    setIsActionLoading(true);
    try {
      await fn();
      if (nextStatusValue) {
        setLocalStatus(nextStatusValue);
      }
      await refreshSales?.();
    } catch (err) {
      setActionError(err?.message || 'Order action failed. Please try again.');
    } finally {
      setIsActionLoading(false);
    }
  };

  const handleOpenOtp = () => {
    if (linkedOtp) {
      onClose();
      setActiveOtpRequest(linkedOtp);
    }
  };

  const handleVerifyAttempt = async (attempt) => {
    const attId = attempt?.attemptId ?? attempt?.id;
    if (!attId || !orderId || actionAttemptId || paymentApiUnavailable) return;
    setActionAttemptId(attId);
    setPaymentError('');
    setPaymentSuccess('');
    try {
      await verifyFarmerOrderPayment(orderId, attId);
      setConfirmVerifyAttempt(null);
      const utrLabel = attempt?.utrNumber ?? attempt?.transactionReference ?? '';
      setPaymentSuccess(
        `Verified UTR ${utrLabel} (${formatCurrency(attempt.amount)}).`
      );
      await fetchOrderPayments();
      await refreshSales?.();
    } catch (err) {
      setPaymentError(err?.response?.data?.message || err?.message || 'Failed to verify payment.');
    } finally {
      setActionAttemptId(null);
    }
  };

  const handleRejectAttempt = async (e) => {
    e.preventDefault();
    const attId = rejectAttempt?.attemptId ?? rejectAttempt?.id;
    if (!attId || !orderId || actionAttemptId || paymentApiUnavailable) return;
    if (!rejectReason.trim()) {
      setPaymentError('Rejection reason is required.');
      return;
    }
    setActionAttemptId(attId);
    setPaymentError('');
    setPaymentSuccess('');
    try {
      await rejectFarmerOrderPayment(orderId, attId, rejectReason.trim());
      setRejectAttempt(null);
      setRejectReason('');
      setPaymentSuccess('Payment attempt rejected.');
      await fetchOrderPayments();
      await refreshSales?.();
    } catch (err) {
      setPaymentError(err?.response?.data?.message || err?.message || 'Failed to reject payment.');
    } finally {
      setActionAttemptId(null);
    }
  };

  const unitPrice =
    transaction.pricePerUnit ??
    transaction.rate ??
    (transaction.quantity
      ? Number(transaction.totalAmount || 0) / Number(transaction.quantity)
      : 0);

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 backdrop-blur-[2px] p-3 sm:p-5"
      role="dialog"
      aria-modal="true"
    >
      <div className="bg-white rounded-2xl shadow-2xl border border-slate-200 w-full max-w-5xl max-h-[90vh] flex flex-col overflow-hidden">
        {/* Header (Light Teal) */}
        <div className="bg-[#F0FDFA] border-b border-[#CCFBF1] px-5 py-4 flex items-center justify-between gap-4 shrink-0">
          <div className="min-w-0">
            <div className="flex items-center gap-2.5 flex-wrap">
              <h3 className="text-base sm:text-lg font-bold text-[#0F766E] truncate">
                {transaction.buyerCategory || 'Buyer'} Order Details
              </h3>
              <span className="px-2.5 py-0.5 rounded-full text-xs font-mono font-bold bg-white border border-[#99F6E4] text-[#0F766E]">
                {transaction.transactionId || transaction.id}
              </span>
            </div>
            <p className="text-xs text-slate-600 mt-0.5 truncate">
              Buyer: <strong className="text-slate-800">{transaction.buyerName || '—'}</strong>
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close modal"
            className="p-1.5 rounded-lg text-slate-500 hover:text-slate-800 hover:bg-white/70 transition-colors cursor-pointer shrink-0"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        {/* Scrollable Body */}
        <div className="flex-1 overflow-y-auto p-5 space-y-5">
          {/* 1. Order Fulfilment Pipeline (Shared Animated 7-Stage Pipeline) */}
          <OrderFulfillmentPipeline
            steps={ORDER_STAGES}
            currentIdx={isCancelledOrRejected ? -1 : currentStageIdx}
            orderStatus={isCancelledOrRejected ? (normalizedStatus === 'rejected' ? 'Rejected' : 'Cancelled') : ORDER_STAGES[currentStageIdx]}
            timeline={Array.isArray(transaction.timeline) ? transaction.timeline : []}
            isCancelled={isCancelledOrRejected}
            terminalLabel={normalizedStatus === 'rejected' ? 'Order Rejected' : 'Cancelled — Stock Restored'}
            cancellationReason={transaction.cancelReason || transaction.rejectionReason || ''}
          />

          {/* 2. Existing Three Information Containers */}
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            {/* Card 1: Buyer Information */}
            <div className="bg-slate-50/70 rounded-xl border border-slate-200 p-4 space-y-2.5">
              <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
                {['middleman', 'vendor'].includes(String(transaction.buyerCategory || '').trim().toLowerCase())
                  ? `${transaction.buyerCategory} Details`
                  : 'Buyer Information'}
              </h4>
              <div className="space-y-1.5 text-xs">
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Name</span>
                  <strong className="text-slate-900 text-right">{transaction.buyerName || '—'}</strong>
                </div>
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Category</span>
                  <strong className="text-slate-900 text-right">{transaction.buyerCategory || '—'}</strong>
                </div>
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Mobile Number</span>
                  <strong className="text-slate-900 font-mono text-right">{transaction.buyerMobile || '—'}</strong>
                </div>
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500 shrink-0">Location</span>
                  <strong className="text-slate-900 text-right">
                    {transaction.deliveryAddress || transaction.pickupLocation || 'N/A'}
                  </strong>
                </div>
              </div>
            </div>

            {/* Card 2: Crop & Order Information */}
            <div className="bg-slate-50/70 rounded-xl border border-slate-200 p-4 space-y-2.5">
              <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
                Product Details &amp; Transaction
              </h4>
              <div className="space-y-1.5 text-xs">
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Purchase Transaction ID</span>
                  <strong className="text-[#0F766E] font-mono text-right">{transaction.transactionId || transaction.id}</strong>
                </div>
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Product / Crop</span>
                  <strong className="text-slate-900 text-right">{transaction.cropName || '—'}</strong>
                </div>
                {transaction.variety && (
                  <div className="flex justify-between gap-2">
                    <span className="text-slate-500">Variety</span>
                    <strong className="text-slate-900 text-right">{transaction.variety}</strong>
                  </div>
                )}
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Purchased Quantity</span>
                  <strong className="text-slate-900 text-right">
                    {transaction.quantity} {transaction.unit || ''}
                  </strong>
                </div>
                {transaction.stockAllocationStage && (
                  <div className="flex justify-between gap-2">
                    <span className="text-slate-500">Stock Stage</span>
                    <strong className="text-slate-900 text-right">{transaction.stockAllocationStage}</strong>
                  </div>
                )}
                <div className="flex justify-between gap-2">
                  <span className="text-slate-500">Purchase Date</span>
                  <strong className="text-slate-900 text-right">{formatDate(transaction.date || transaction.orderDate)}</strong>
                </div>
                {transaction.expectedPaymentDate && (
                  <div className="flex justify-between gap-2">
                    <span className="text-slate-500">Expected Payment Date</span>
                    <strong className="text-slate-900 text-right">{formatDate(transaction.expectedPaymentDate)}</strong>
                  </div>
                )}
              </div>
            </div>

            {/* Card 3: Pricing, Payable & Status */}
            {(() => {
              const isTradePartnerOrder = ['middleman', 'vendor'].includes(
                String(transaction.buyerCategory || '').trim().toLowerCase()
              );
              const subtotalVal = Number(
                transaction.subtotal ??
                  (Number(transaction.quantity || 0) * Number(unitPrice || 0) || transaction.totalAmount || 0)
              );
              const totalVal = isTradePartnerOrder
                ? Number(transaction.farmerPayable ?? subtotalVal)
                : Number(transaction.totalAmount || 0);
              const receivedVal =
                transaction.verifiedPaidAmount != null
                  ? Number(transaction.verifiedPaidAmount)
                  : transaction.amountReceived != null
                  ? Number(transaction.amountReceived)
                  : String(transaction.paymentStatus || '').toLowerCase() === 'paid'
                  ? totalVal
                  : 0;
              const dueVal = isCancelledOrRejected
                ? 0
                : transaction.dueAmount ??
                  transaction.remainingBalance ??
                  transaction.outstandingBalance ??
                  Math.max(0, totalVal - receivedVal);
              const taxAndDelivery =
                Number(transaction.tax || 0) +
                Number(transaction.deliveryCharges || 0) +
                Number(transaction.otherCharges || 0);

              return (
                <div className="bg-slate-50/70 rounded-xl border border-slate-200 p-4 space-y-2.5">
                  <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E]">
                    {isTradePartnerOrder ? 'Payable & Payment Summary' : 'Pricing, Tax & Status'}
                  </h4>
                  <div className="space-y-1.5 text-xs">
                    <div className="flex justify-between gap-2">
                      <span className="text-slate-500">Purchase Rate</span>
                      <strong className="text-slate-900 text-right">
                        {formatCurrency(unitPrice)} / {transaction.unit || 'Unit'}
                      </strong>
                    </div>
                    <div className="flex justify-between gap-2">
                      <span className="text-slate-500">Product Subtotal</span>
                      <strong className="text-slate-900 text-right">
                        {formatCurrency(subtotalVal)}
                      </strong>
                    </div>
                    {!isTradePartnerOrder && (
                      <>
                        <div className="flex justify-between gap-2">
                          <span className="text-slate-500">Discount</span>
                          <strong className="text-slate-900 text-right">
                            -{formatCurrency(transaction.discount || 0)}
                          </strong>
                        </div>
                        <div className="flex justify-between gap-2">
                          <span className="text-slate-500">Tax &amp; Delivery</span>
                          <strong className="text-slate-900 text-right">
                            {formatCurrency(taxAndDelivery)}
                          </strong>
                        </div>
                      </>
                    )}
                    <div className="flex justify-between gap-2 pt-1 border-t border-slate-200">
                      <span className="text-slate-700 font-semibold">
                        {isTradePartnerOrder ? 'Farmer Payable' : 'Total Order Value'}
                      </span>
                      <strong className="text-[#0F766E] font-bold text-right">
                        {formatCurrency(totalVal)}
                      </strong>
                    </div>
                    <div className="flex justify-between gap-2">
                      <span className="text-slate-500">
                        {isTradePartnerOrder ? 'Amount Paid' : 'Amount Received'}
                      </span>
                      <strong className="text-emerald-700 font-semibold text-right">
                        {formatCurrency(receivedVal)}
                      </strong>
                    </div>
                    <div className="flex justify-between gap-2">
                      <span className="text-slate-500">
                        {isTradePartnerOrder ? 'Remaining Payable' : 'Outstanding Balance'}
                      </span>
                      <strong className="text-slate-900 font-semibold text-right">
                        {formatCurrency(dueVal)}
                      </strong>
                    </div>
                    <div className="flex justify-between items-center gap-2 pt-1">
                      <span className="text-slate-500">OTP Status</span>
                      <StatusBadge status={transaction.otpStatus} />
                    </div>
                    <div className="flex justify-between items-center gap-2">
                      <span className="text-slate-500">Payment Status</span>
                      <StatusBadge status={transaction.paymentStatus} />
                    </div>
                    <div className="flex justify-between items-center gap-2">
                      <span className="text-slate-500">Order Status</span>
                      <StatusBadge status={localStatus} />
                    </div>
                  </div>
                </div>
              );
            })()}
          </div>

          {/* 4. Ordered Items Table */}
          <div>
            <h4 className="text-xs font-bold uppercase tracking-wider text-[#0F766E] mb-2.5">
              Ordered Items
            </h4>
            <div className="overflow-x-auto border border-slate-200 rounded-xl">
              <table className="w-full text-xs border-collapse">
                <thead>
                  <tr className="bg-[#F0FDFA] border-b border-[#CCFBF1] text-[#0F766E]">
                    <th className="py-2.5 px-3.5 text-left font-bold">Crop / Product</th>
                    <th className="py-2.5 px-3.5 text-left font-bold">Crop Reference</th>
                    <th className="py-2.5 px-3.5 text-right font-bold">Quantity</th>
                    <th className="py-2.5 px-3.5 text-right font-bold">Unit Price</th>
                    <th className="py-2.5 px-3.5 text-right font-bold">Line Total</th>
                  </tr>
                </thead>
                <tbody>
                  <tr className="border-b border-slate-100 last:border-b-0">
                    <td className="py-2.5 px-3.5 font-semibold text-slate-900">
                      {transaction.cropName || '—'}
                      {transaction.variety ? ` (${transaction.variety})` : ''}
                    </td>
                    <td className="py-2.5 px-3.5 font-mono text-slate-600">
                      {transaction.cropId || transaction.batchCode || transaction.id}
                    </td>
                    <td className="py-2.5 px-3.5 text-right font-semibold text-slate-800">
                      {transaction.quantity} {transaction.unit || ''}
                    </td>
                    <td className="py-2.5 px-3.5 text-right text-slate-700">
                      {formatCurrency(unitPrice)}
                    </td>
                    <td className="py-2.5 px-3.5 text-right font-bold text-[#0F766E]">
                      {formatCurrency(transaction.totalAmount)}
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>

          {/* Payment Summary & UTR Verification History */}
          <div className="rounded-xl border border-slate-200 overflow-hidden text-xs">
            <div className="px-4 py-2.5 bg-[#F0FDFA] border-b border-[#CCFBF1] flex items-center justify-between flex-wrap gap-2">
              <span className="font-bold text-[#0F766E] uppercase tracking-wider">
                Payment Summary &amp; UTR Verification
              </span>
              <div className="flex items-center gap-2">
                {(paymentData?.paymentMode || transaction.paymentMode) && (
                  <span className="px-2.5 py-0.5 rounded-full bg-white border border-[#99F6E4] text-[#0F766E] font-semibold">
                    Mode: {paymentData?.paymentMode || transaction.paymentMode}
                  </span>
                )}
                {(paymentData?.paymentType || (Number(paymentData?.verifiedPaidAmount ?? transaction.amountReceived ?? 0) > 0 && Number(paymentData?.remainingBalance ?? transaction.outstandingBalance ?? 0) > 0 ? 'Partial Payment' : null)) && (
                  <span className="px-2.5 py-0.5 rounded-full bg-amber-50 border border-amber-200 text-amber-800 font-semibold">
                    {paymentData?.paymentType || 'Partial Payment'}
                  </span>
                )}
              </div>
            </div>

            <div className="p-4 space-y-3">
              {paymentApiUnavailable && (
                <div className="p-2.5 rounded-lg bg-amber-50 border border-amber-200 text-amber-800 font-medium">
                  Farmer order payment history &amp; UTR verification API (`/api/v1/farmer/orders/{orderId}/payments`) is not yet available on the backend. Showing order-level payment details only.
                </div>
              )}
              {paymentError && (
                <div className="p-2.5 rounded-lg bg-red-50 border border-red-200 text-red-700 font-medium">
                  {paymentError}
                </div>
              )}
              {paymentSuccess && (
                <div className="p-2.5 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-700 font-medium">
                  {paymentSuccess}
                </div>
              )}

              {paymentLoading && !paymentData ? (
                <div className="text-slate-500 py-2">Loading payment details...</div>
              ) : (
                <>
                  <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-3 bg-slate-50/70 p-3 rounded-lg border border-slate-200">
                    <div>
                      <span className="text-slate-500 block">Order Total</span>
                      <strong className="text-slate-900">
                        {formatCurrency(paymentData?.totalAmount ?? paymentData?.orderTotal ?? transaction.totalAmount ?? 0)}
                      </strong>
                    </div>
                    <div>
                      <span className="text-slate-500 block">Paid Amount</span>
                      <strong className="text-emerald-700">
                        {formatCurrency(paymentData?.paidAmount ?? paymentData?.verifiedPaidAmount ?? transaction.amountReceived ?? 0)}
                      </strong>
                    </div>
                    <div>
                      <span className="text-slate-500 block">Pending Verification</span>
                      <strong className="text-amber-700">
                        {formatCurrency(paymentData?.pendingVerificationAmount ?? 0)}
                      </strong>
                    </div>
                    <div>
                      <span className="text-slate-500 block">Remaining Balance</span>
                      <strong className="text-[#0F766E]">
                        {formatCurrency(
                          paymentData?.remainingAmount ??
                            paymentData?.remainingBalance ??
                            paymentData?.availableToPay ??
                            transaction.outstandingBalance ??
                            Math.max(
                              0,
                              Number(transaction.totalAmount || 0) -
                                Number(transaction.amountReceived || 0)
                            )
                        )}
                      </strong>
                    </div>
                    <div className="min-w-0">
                      <span className="text-slate-500 block">UTR Number</span>
                      <strong className="font-mono text-slate-900 break-all">
                        {paymentData?.utrNumber || transaction.utrNumber || 'N/A'}
                      </strong>
                    </div>
                    <div>
                      <span className="text-slate-500 block">Payment Status</span>
                      <StatusBadge status={paymentData?.paymentStatus || transaction.paymentStatus} />
                    </div>
                  </div>

                  {Array.isArray(paymentData?.attempts) && paymentData.attempts.length > 0 ? (
                    <div className="overflow-x-auto border border-slate-200 rounded-lg">
                      <table className="w-full text-left border-collapse">
                        <thead>
                          <tr className="bg-[#F0FDFA] border-b border-[#CCFBF1] text-[#0F766E]">
                            <th className="px-3 py-2 font-bold uppercase">Date</th>
                            <th className="px-3 py-2 font-bold uppercase">Buyer</th>
                            <th className="px-3 py-2 font-bold uppercase">UTR</th>
                            <th className="px-3 py-2 font-bold uppercase">Method</th>
                            <th className="px-3 py-2 font-bold uppercase text-right">Amount</th>
                            <th className="px-3 py-2 font-bold uppercase">Status</th>
                            <th className="px-3 py-2 font-bold uppercase text-right">Actions</th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-slate-100">
                          {paymentData.attempts.map((att, idx) => {
                            const attId = att.attemptId ?? att.id;
                            const attUtr = att.utrNumber ?? att.transactionReference;
                            const attStatus = att.verificationStatus ?? att.attemptStatus ?? 'Pending Verification';
                            const isPendingVerif =
                              String(attStatus).trim().toLowerCase() === 'pending verification';

                            return (
                              <tr key={attId ?? `att-${idx}`}>
                                <td className="px-3 py-2 text-slate-600 whitespace-nowrap">
                                  {formatDate(att.submittedAt || att.transactionDate)}
                                </td>
                                <td className="px-3 py-2 font-medium text-slate-900">
                                  {transaction.buyerName || transaction.buyerCategory || 'Buyer'}
                                </td>
                                <td className="px-3 py-2 font-mono text-slate-900">
                                  {attUtr || 'N/A'}
                                </td>
                                <td className="px-3 py-2">{att.paymentMethod || '—'}</td>
                                <td className="px-3 py-2 text-right font-bold text-slate-900">
                                  {formatCurrency(att.amount ?? 0)}
                                </td>
                                <td className="px-3 py-2">
                                  <StatusBadge status={attStatus} />
                                  {String(attStatus).toLowerCase() === 'rejected' && att.rejectionReason && (
                                    <span className="block text-[10px] text-red-600 mt-0.5">
                                      {att.rejectionReason}
                                    </span>
                                  )}
                                </td>
                                <td className="px-3 py-2 text-right whitespace-nowrap">
                                  {isPendingVerif && Boolean(attId) ? (
                                    <div className="inline-flex items-center gap-1.5">
                                      <button
                                        type="button"
                                        disabled={Boolean(actionAttemptId) || paymentApiUnavailable}
                                        onClick={() => setConfirmVerifyAttempt(att)}
                                        className="px-2.5 py-1 rounded-md bg-emerald-600 text-white font-semibold hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                                      >
                                        Verify
                                      </button>
                                      <button
                                        type="button"
                                        disabled={Boolean(actionAttemptId) || paymentApiUnavailable}
                                        onClick={() => {
                                          setRejectAttempt(att);
                                          setRejectReason('');
                                        }}
                                        className="px-2.5 py-1 rounded-md bg-red-600 text-white font-semibold hover:bg-red-700 disabled:opacity-50 cursor-pointer"
                                      >
                                        Reject
                                      </button>
                                    </div>
                                  ) : (
                                    <span className="text-slate-400">—</span>
                                  )}
                                </td>
                              </tr>
                            );
                          })}
                        </tbody>
                      </table>
                    </div>
                  ) : (
                    <div className="text-slate-500 py-1">No UTR payment attempts submitted yet.</div>
                  )}

                  {confirmVerifyAttempt && (
                    <div className="p-3 rounded-lg bg-emerald-50 border border-emerald-200 flex flex-wrap items-center justify-between gap-2">
                      <span className="text-emerald-900 font-medium">
                        Confirm verifying UTR <strong>{confirmVerifyAttempt.utrNumber ?? confirmVerifyAttempt.transactionReference}</strong> for{' '}
                        <strong>{formatCurrency(confirmVerifyAttempt.amount)}</strong>?
                      </span>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          disabled={Boolean(actionAttemptId)}
                          onClick={() => handleVerifyAttempt(confirmVerifyAttempt)}
                          className="px-3 py-1 rounded-md bg-emerald-700 text-white font-semibold hover:bg-emerald-800 disabled:opacity-50 cursor-pointer"
                        >
                          {actionAttemptId === (confirmVerifyAttempt.attemptId ?? confirmVerifyAttempt.id) ? 'Verifying...' : 'Confirm Verify'}
                        </button>
                        <button
                          type="button"
                          disabled={Boolean(actionAttemptId)}
                          onClick={() => setConfirmVerifyAttempt(null)}
                          className="px-3 py-1 rounded-md border border-emerald-300 text-emerald-800 font-semibold hover:bg-emerald-100 cursor-pointer"
                        >
                          Cancel
                        </button>
                      </div>
                    </div>
                  )}

                  {rejectAttempt && (
                    <form onSubmit={handleRejectAttempt} className="p-3 rounded-lg bg-red-50 border border-red-200 space-y-2">
                      <div className="font-medium text-red-900">
                        Reject UTR <strong>{rejectAttempt.utrNumber ?? rejectAttempt.transactionReference}</strong> ({formatCurrency(rejectAttempt.amount)})
                      </div>
                      <input
                        type="text"
                        value={rejectReason}
                        onChange={(e) => setRejectReason(e.target.value)}
                        placeholder="Enter rejection reason (required)"
                        className="w-full px-3 py-1.5 rounded-md border border-red-300 bg-white text-xs focus:outline-none focus:ring-2 focus:ring-red-500"
                        required
                      />
                      <div className="flex items-center gap-2">
                        <button
                          type="submit"
                          disabled={Boolean(actionAttemptId)}
                          className="px-3 py-1 rounded-md bg-red-700 text-white font-semibold hover:bg-red-800 disabled:opacity-50 cursor-pointer"
                        >
                          {actionAttemptId === (rejectAttempt.attemptId ?? rejectAttempt.id) ? 'Rejecting...' : 'Confirm Reject'}
                        </button>
                        <button
                          type="button"
                          disabled={Boolean(actionAttemptId)}
                          onClick={() => setRejectAttempt(null)}
                          className="px-3 py-1 rounded-md border border-red-300 text-red-800 font-semibold hover:bg-red-100 cursor-pointer"
                        >
                          Cancel
                        </button>
                      </div>
                    </form>
                  )}
                </>
              )}
            </div>
          </div>

          {/* 5. Dispatch & Transport Details + Live Vehicle Tracking */}
          {['middleman', 'vendor', 'customer'].includes(String(transaction.buyerCategory || '').toLowerCase()) &&
            ['confirmed', 'accepted', 'processing', 'packed', 'shipped', 'delivered', 'completed'].includes(normalizedStatus) && (
            <MiddlemanOrderTransportTrackingSection transaction={transaction} />
          )}

          {actionError && (
            <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-red-700 text-xs font-semibold">
              {actionError}
            </div>
          )}
        </div>

        {/* Sticky Footer */}
        <div className="bg-slate-50 border-t border-slate-200 px-5 py-3.5 flex items-center justify-between gap-3 flex-wrap shrink-0">
          <div className="flex items-center gap-2 flex-wrap">
            <button
              type="button"
              onClick={() => window.print()}
              disabled={isActionLoading}
              className="h-9 px-3.5 rounded-lg bg-white hover:bg-slate-100 text-slate-700 border border-slate-300 text-xs font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
            >
              <Printer className="w-3.5 h-3.5" />
              <span>Print Order Sheet</span>
            </button>

            {linkedOtp && (
              <button
                type="button"
                onClick={handleOpenOtp}
                disabled={isActionLoading}
                className="h-9 px-3.5 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
              >
                <span>🔐 Enter OTP</span>
              </button>
            )}
          </div>

          <div className="flex items-center gap-2 flex-wrap">
            {canCancel && (
              <button
                type="button"
                disabled={isActionLoading}
                onClick={() => {
                  const reason = window.prompt('Enter cancellation reason:');
                  if (reason && reason.trim()) {
                    runOrderAction('Cancelled', () => cancelFarmerOrder(orderId, reason.trim()));
                  }
                }}
                className="h-9 px-3.5 rounded-lg bg-[#FEF2F2] hover:bg-[#FEE2E2] text-[#DC2626] border border-[#FECACA] text-xs font-semibold cursor-pointer disabled:opacity-50"
              >
                Cancel Order
              </button>
            )}

            {nextStage && (
              <button
                type="button"
                disabled={isActionLoading}
                title={nextStage.label}
                onClick={() =>
                  runOrderAction(nextStage.next, () =>
                    nextStage.next === 'Accepted'
                      ? acceptFarmerOrder(orderId)
                      : updateFarmerOrderStatus(orderId, nextStage.next)
                  )
                }
                className="h-9 px-4 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-semibold inline-flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
              >
                <span>{isActionLoading ? 'Updating...' : nextStage.label}</span>
                {!isActionLoading && <ArrowRight className="w-3.5 h-3.5" />}
              </button>
            )}

            <button
              type="button"
              onClick={onClose}
              disabled={isActionLoading}
              className="h-9 px-3.5 rounded-lg bg-white hover:bg-slate-100 text-slate-700 border border-slate-300 text-xs font-semibold cursor-pointer disabled:opacity-50"
            >
              Close
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}

export default TransactionModal;
