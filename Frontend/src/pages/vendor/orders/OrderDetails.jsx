import { useState, useEffect, useCallback } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  MapPin,
  Package,
  ShieldCheck,
  ArrowRight,
  XCircle,
  Printer,
  CheckCircle2,
  AlertTriangle,
} from 'lucide-react';
import { useVendor } from '../../../hooks/useVendor';
import apiClient from '../../../API/Config';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';
import { VALID_ORDER_TRANSITIONS } from '../../../utils/constants';
import { printDocumentSummary } from '../../../utils/exportUtils';
import VendorModal from '../VendorModal';
import VendorStatusBadge from '../VendorStatusBadge';
import OrderStatusTimeline from './OrderStatusTimeline';
import DispatchTransportSection from './DispatchTransportSection';

export default function OrderDetails({ order, isOpen, onClose }) {
  const navigate = useNavigate();
  const {
    updateOrderStatus,
    confirmations,
    verifyTransactionOtp,
  } = useVendor();

  const [showCancelPrompt, setShowCancelPrompt] = useState(false);
  const [cancellationReason, setCancellationReason] = useState('');
  const [cancelError, setCancelError] = useState('');
  const [otpInput, setOtpInput] = useState('');

  const [paymentData, setPaymentData] = useState(null);
  const [paymentLoading, setPaymentLoading] = useState(false);
  const [paymentError, setPaymentError] = useState('');
  const [paymentSuccess, setPaymentSuccess] = useState('');
  const [actionAttemptId, setActionAttemptId] = useState(null);
  const [confirmVerifyAttempt, setConfirmVerifyAttempt] = useState(null);
  const [rejectAttempt, setRejectAttempt] = useState(null);
  const [rejectReason, setRejectReason] = useState('');

  const fetchOrderPayments = useCallback(async () => {
    if (!order?.id) return;
    setPaymentLoading(true);
    setPaymentError('');
    try {
      const res = await apiClient.get(`/api/v1/vendor/orders/${order.id}/payments`);
      setPaymentData(res?.data?.data ?? res?.data ?? null);
    } catch (err) {
      setPaymentError(err?.response?.data?.message || err?.message || 'Failed to load payment details.');
    } finally {
      setPaymentLoading(false);
    }
  }, [order?.id]);

  useEffect(() => {
    if (isOpen && order?.id) {
      setPaymentSuccess('');
      fetchOrderPayments();
    }
  }, [isOpen, order?.id, fetchOrderPayments]);

  const handleVerifyAttempt = async (attempt) => {
    if (!attempt || actionAttemptId) return;
    setActionAttemptId(attempt.id);
    setPaymentError('');
    setPaymentSuccess('');
    try {
      await apiClient.post(`/api/v1/vendor/orders/${order.id}/payments/${attempt.id}/verify`, {});
      setConfirmVerifyAttempt(null);
      setPaymentSuccess(`Verified UTR ${attempt.transactionReference || ''} (${formatCurrency(attempt.amount)}).`);
      await fetchOrderPayments();
    } catch (err) {
      setPaymentError(err?.response?.data?.message || err?.message || 'Failed to verify payment.');
    } finally {
      setActionAttemptId(null);
    }
  };

  const handleRejectAttempt = async (e) => {
    e.preventDefault();
    if (!rejectAttempt || actionAttemptId) return;
    if (!rejectReason.trim()) {
      setPaymentError('Rejection reason is required.');
      return;
    }
    setActionAttemptId(rejectAttempt.id);
    setPaymentError('');
    setPaymentSuccess('');
    try {
      await apiClient.post(`/api/v1/vendor/orders/${order.id}/payments/${rejectAttempt.id}/reject`, {
        reason: rejectReason.trim(),
      });
      setRejectAttempt(null);
      setRejectReason('');
      setPaymentSuccess('Payment attempt rejected.');
      await fetchOrderPayments();
    } catch (err) {
      setPaymentError(err?.response?.data?.message || err?.message || 'Failed to reject payment.');
    } finally {
      setActionAttemptId(null);
    }
  };

  if (!order) return null;

  const allowedTransitions = VALID_ORDER_TRANSITIONS[order.orderStatus] || [];
  const nextForwardStatus = allowedTransitions.find((s) => s !== 'Cancelled') || null;
  const canCancel = allowedTransitions.includes('Cancelled');

  const linkedOtp = confirmations.find(
    (c) => c.id === order.otpId || c.transactionId === order.salesId
  );

  const handleAdvanceStatus = async () => {
    if (!nextForwardStatus) return;
    await updateOrderStatus(
      order.id,
      nextForwardStatus,
      `Order advanced from ${order.orderStatus} to ${nextForwardStatus}`
    );
  };

  const handleConfirmCancellation = async (e) => {
    e.preventDefault();
    if (!cancellationReason.trim()) {
      setCancelError('Please provide a valid cancellation reason before cancelling.');
      return;
    }
    const res = await updateOrderStatus(order.id, 'Cancelled', cancellationReason.trim());
    if (res?.success) {
      setShowCancelPrompt(false);
      setCancellationReason('');
      setCancelError('');
    }
  };

  const handleInlineOtpVerify = async () => {
    const codeToUse = otpInput.trim();
    if (!codeToUse) return;
    const res = await verifyTransactionOtp({
      otpId: order.otpId || linkedOtp?.id,
      transactionId: order.salesId,
      enteredCode: codeToUse,
    });
    if (res?.success) {
      setOtpInput('');
    }
  };

  const handlePrintOrder = () => {
    printDocumentSummary({
      title: `Customer Order Fulfilment Sheet – ${order.id}`,
      subtitle: `Sales Ref: ${order.salesId} | Customer: ${order.customerName}`,
      metadata: [
        { label: 'Order ID', value: order.id },
        { label: 'Sales Invoice ID', value: order.salesId || '—' },
        { label: 'Customer Name', value: order.customerName },
        { label: 'Mobile Number', value: order.mobileNumber || '—' },
        { label: 'Delivery Address', value: order.deliveryAddress || '—' },
        { label: 'Order Date', value: formatDate(order.orderDate) },
        { label: 'Expected Delivery', value: formatDate(order.expectedDeliveryDate) },
        { label: 'UTR Number', value: order.utrNumber || 'N/A' },
        { label: 'OTP Confirmation', value: order.otpStatus },
        { label: 'Payment Status', value: order.paymentStatus },
        { label: 'Current Order Status', value: order.orderStatus },
      ],
      items: [
        {
          Product: order.product,
          'Batch References': (order.batchReferences || []).join(', ') || 'Standard',
          Quantity: `${order.quantity} ${order.unit}`,
          'Unit Price': formatCurrency(order.price),
          Discount: formatCurrency(order.discount || 0),
          'Tax & Delivery': formatCurrency(
            Number(order.tax || 0) + Number(order.deliveryCharges || 0)
          ),
          'Total Amount': formatCurrency(order.totalAmount),
        },
      ],
    });
  };

  return (
    <VendorModal
      isOpen={isOpen}
      onClose={() => {
        setShowCancelPrompt(false);
        setCancelError('');
        onClose();
      }}
      title={`Customer Order Details – ${order.id}`}
      subtitle={`Sales Invoice: ${order.salesId} | Customer: ${order.customerName} (${order.customerId})`}
      size="xl"
      footer={
        <div className="flex flex-wrap items-center justify-between w-full gap-2">
          <button
            type="button"
            onClick={handlePrintOrder}
            className="inline-flex items-center gap-1.5 px-3 py-2 text-xs font-semibold rounded-lg border border-brand-border bg-brand-surface text-brand-text hover:bg-brand-light/40 transition-colors cursor-pointer"
          >
            <Printer className="w-3.5 h-3.5 text-brand-primary" />
            Print Order Sheet
          </button>

          <div className="flex flex-wrap items-center gap-2">
            {canCancel && !showCancelPrompt && (
              <button
                type="button"
                onClick={() => setShowCancelPrompt(true)}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold rounded-lg border border-red-200 bg-red-50 text-brand-error hover:bg-red-100 transition-colors cursor-pointer"
              >
                <XCircle className="w-3.5 h-3.5" />
                Cancel Order
              </button>
            )}

            {nextForwardStatus && (
              <button
                type="button"
                onClick={handleAdvanceStatus}
                className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
              >
                <span>Mark as {nextForwardStatus}</span>
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            )}

            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 text-xs font-semibold rounded-lg border border-brand-border text-brand-text hover:bg-brand-background cursor-pointer"
            >
              Close
            </button>
          </div>
        </div>
      }
    >
      <div className="space-y-5">
        {/* Cancellation Confirmation Box (when triggered) */}
        {showCancelPrompt && (
          <form
            onSubmit={handleConfirmCancellation}
            className="p-4 rounded-xl bg-red-50 border border-red-200 space-y-3"
          >
            <div className="flex items-start gap-2.5 text-brand-error">
              <AlertTriangle className="w-5 h-5 shrink-0 mt-0.5" />
              <div className="text-xs">
                <h4 className="font-bold text-sm">
                  Confirm Order Cancellation ({order.id})
                </h4>
                <p>
                  Cancelling this order will automatically restore{' '}
                  <strong>
                    {order.quantity} {order.unit}
                  </strong>{' '}
                  of <strong>{order.product}</strong> back into Finished Products Inventory.
                </p>
              </div>
            </div>

            <div>
              <label className="block text-xs font-bold text-brand-text mb-1">
                Mandatory Cancellation Reason <span className="text-brand-error">*</span>
              </label>
              <input
                type="text"
                value={cancellationReason}
                onChange={(e) => {
                  setCancellationReason(e.target.value);
                  if (cancelError) setCancelError('');
                }}
                placeholder="e.g., Customer requested schedule change / Transport unavailable..."
                className="w-full px-3 py-2 text-xs rounded-lg border border-red-300 bg-white text-brand-text focus:outline-none focus:ring-2 focus:ring-brand-error"
              />
              {cancelError && (
                <p className="text-xs font-semibold text-brand-error mt-1">{cancelError}</p>
              )}
            </div>

            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => {
                  setShowCancelPrompt(false);
                  setCancelError('');
                }}
                className="px-3 py-1.5 text-xs font-semibold rounded-lg border border-brand-border bg-white text-brand-text cursor-pointer"
              >
                Keep Order Active
              </button>
              <button
                type="submit"
                className="px-3.5 py-1.5 text-xs font-bold rounded-lg bg-brand-error text-white hover:bg-red-700 cursor-pointer"
              >
                Confirm Cancellation & Restore Stock
              </button>
            </div>
          </form>
        )}

        {/* Quick OTP Verification Prompt if Order is New & OTP is still Pending */}
        {order.orderStatus === 'New' &&
          !['Verified', 'Confirmed', 'Not Required', 'Bypassed', 'Cancelled', 'Rejected'].includes(
            order.otpStatus
          ) && (
          <div className="p-4 rounded-xl bg-amber-50 border border-amber-200 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
            <div className="text-xs text-amber-950 space-y-0.5">
              <span className="font-bold flex items-center gap-1.5 text-brand-warning">
                <ShieldCheck className="w-4 h-4" />
                Customer OTP Verification Required to Confirm Order
              </span>
              <p>
                {linkedOtp?.demoOtpCode ? (
                  <>
                    Dev OTP for <strong>{order.customerName}</strong>:{' '}
                    <strong className="font-mono bg-white px-2 py-0.5 rounded border border-amber-300">
                      {linkedOtp.demoOtpCode}
                    </strong>
                  </>
                ) : (
                  <>
                    Enter the 6-digit OTP sent to <strong>{order.customerName}</strong> to confirm this order.
                  </>
                )}
              </p>
            </div>

            <div className="flex items-center gap-2">
              <input
                type="text"
                maxLength={6}
                value={otpInput}
                onChange={(e) => setOtpInput(e.target.value)}
                placeholder="Enter 6-digit OTP"
                className="w-28 px-2.5 py-1.5 text-xs font-mono font-bold rounded-lg border border-amber-300 bg-white text-brand-text"
              />
              <button
                type="button"
                onClick={handleInlineOtpVerify}
                className="px-3 py-1.5 text-xs font-bold rounded-lg bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
              >
                Verify & Confirm Order
              </button>
            </div>
          </div>
        )}

        {/* Order Status Timeline */}
        <OrderStatusTimeline
          currentStatus={order.orderStatus}
          timeline={order.timeline || []}
          cancellationReason={order.cancellationReason || order.cancelReason || ''}
        />

        {/* Dispatch & Transport Details (for Accepted orders) */}
        <DispatchTransportSection order={order} />

        {/* Customer, Product & Financial Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4 text-xs">
          {/* Customer Info */}
          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <MapPin className="w-4 h-4 text-brand-primary" />
              Customer & Delivery
            </h4>
            <div>
              <span className="text-brand-muted block">Customer Name</span>
              <span className="font-bold text-brand-text">{order.customerName}</span>
            </div>
            <div>
              <span className="text-brand-muted block">Business Name</span>
              <span className="font-medium text-brand-text">
                {order.businessName || 'Direct Buyer'}
              </span>
            </div>
            <div>
              <span className="text-brand-muted block">Mobile Number</span>
              <span className="font-semibold text-brand-text">
                {order.mobileNumber || '—'}
              </span>
            </div>
            <div>
              <span className="text-brand-muted block">Delivery Address</span>
              <span className="font-medium text-brand-text">
                {order.deliveryAddress || '—'}
              </span>
            </div>
          </div>

          {/* Product & Batch Info */}
          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <Package className="w-4 h-4 text-brand-primary" />
              Product & Batch References
            </h4>
            <div>
              <span className="text-brand-muted block">Finished Product</span>
              <span className="font-bold text-brand-primary">{order.product}</span>
            </div>
            <div>
              <span className="text-brand-muted block">Traceable Batch Reference(s)</span>
              <span className="font-mono font-semibold text-brand-text">
                {(order.batchReferences || []).join(', ') || 'Standard Batch'}
              </span>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-brand-muted block">Order Quantity</span>
                <span className="font-bold text-brand-text">
                  {order.quantity} {order.unit}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Stock Stage</span>
                <span className="font-semibold text-brand-primary">
                  {order.stockAllocationStage || 'Reserved'}
                </span>
              </div>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-brand-muted block">Order Date</span>
                <span className="font-medium">{formatDate(order.orderDate)}</span>
              </div>
              <div>
                <span className="text-brand-muted block">Expected Delivery</span>
                <span className="font-semibold text-brand-primary">
                  {formatDate(order.expectedDeliveryDate)}
                </span>
              </div>
            </div>
            <div>
              <span className="text-brand-muted block">UTR Number</span>
              {(() => {
                const utrVal =
                  order.utrNumber ||
                  order.utr ||
                  order.paymentReference ||
                  order.referenceNumber ||
                  order.transactionReference ||
                  '';
                return utrVal ? (
                  <span
                    className="font-mono font-semibold text-brand-text break-all"
                    title={utrVal}
                  >
                    {utrVal}
                  </span>
                ) : (
                  <span className="text-brand-muted">N/A</span>
                );
              })()}
            </div>
          </div>

          {/* Financial & Confirmation Summary */}
          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/50 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <CheckCircle2 className="w-4 h-4 text-brand-primary" />
              Pricing, Tax & Status
            </h4>
            <div className="flex justify-between">
              <span className="text-brand-muted">Unit Price</span>
              <span className="font-semibold">{formatCurrency(order.price)}</span>
            </div>
            <div className="flex justify-between">
              <span className="text-brand-muted">Subtotal</span>
              <span className="font-semibold">
                {formatCurrency(order.subtotal || order.quantity * order.price)}
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-brand-muted">Discount</span>
              <span className="text-brand-error font-semibold">
                - {formatCurrency(order.discount || 0)}
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-brand-muted">Tax & Delivery</span>
              <span className="font-semibold">
                +{' '}
                {formatCurrency(
                  Number(order.tax || 0) + Number(order.deliveryCharges || 0)
                )}
              </span>
            </div>
            <div className="pt-1.5 border-t border-brand-border flex justify-between text-sm font-extrabold text-brand-primary">
              <span>Total Order Value</span>
              <span>{formatCurrency(order.totalAmount)}</span>
            </div>
            {(() => {
              const totalVal = Number(order.totalAmount ?? 0);
              const rawPaid = Number(order.receivedAmount ?? order.amountReceived ?? order.paidAmount ?? 0);
              const receivedVal =
                rawPaid > 0
                  ? rawPaid
                  : String(order.paymentStatus || '').toLowerCase() === 'paid'
                    ? totalVal
                    : 0;
              const dueVal =
                order.dueAmount != null && Number(order.dueAmount) !== totalVal
                  ? Number(order.dueAmount)
                  : Math.max(0, totalVal - receivedVal);
              return (
                <>
                  <div className="flex justify-between">
                    <span className="text-brand-muted">Amount Received</span>
                    <span className="font-semibold text-brand-success">
                      {formatCurrency(receivedVal)}
                    </span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-brand-muted">Outstanding Balance</span>
                    <span className="font-semibold text-brand-text">
                      {formatCurrency(dueVal)}
                    </span>
                  </div>
                </>
              );
            })()}
            <div className="pt-2 border-t border-brand-border/60 flex items-center justify-between">
              <span className="text-brand-muted">OTP Status:</span>
              <VendorStatusBadge status={order.otpStatus} />
            </div>
            <div className="flex items-center justify-between">
              <span className="text-brand-muted">Payment Status:</span>
              <VendorStatusBadge status={order.paymentStatus} />
            </div>
            <div className="flex items-center justify-between">
              <span className="text-brand-muted">Order Status:</span>
              <VendorStatusBadge status={order.orderStatus} />
            </div>
          </div>
        </div>

        {/* Payment Summary & UTR Verification History */}
        <div className="rounded-xl border border-brand-border overflow-hidden text-xs">
          <div className="px-4 py-2.5 bg-brand-background/70 border-b border-brand-border flex items-center justify-between">
            <span className="font-bold text-brand-text">Payment Summary &amp; UTR Verification</span>
            {paymentData?.paymentMode && (
              <span className="px-2 py-0.5 rounded-full bg-brand-light text-brand-primary font-semibold">
                Mode: {paymentData.paymentMode}
              </span>
            )}
          </div>

          <div className="p-4 space-y-3">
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
              <div className="text-brand-muted py-2">Loading payment details...</div>
            ) : (
              <>
                <div className="grid grid-cols-2 sm:grid-cols-5 gap-3 bg-brand-background/40 p-3 rounded-lg border border-brand-border">
                  <div>
                    <span className="text-brand-muted block">Order Total</span>
                    <strong className="text-brand-text">{formatCurrency(paymentData?.orderTotal ?? order.totalAmount ?? 0)}</strong>
                  </div>
                  <div>
                    <span className="text-brand-muted block">Verified Paid</span>
                    <strong className="text-emerald-700">{formatCurrency(paymentData?.verifiedPaidAmount ?? 0)}</strong>
                  </div>
                  <div>
                    <span className="text-brand-muted block">Pending Verification</span>
                    <strong className="text-amber-700">{formatCurrency(paymentData?.pendingVerificationAmount ?? 0)}</strong>
                  </div>
                  <div>
                    <span className="text-brand-muted block">Remaining Balance</span>
                    <strong className="text-brand-primary">{formatCurrency(paymentData?.remainingBalance ?? order.outstandingBalance ?? 0)}</strong>
                  </div>
                  <div>
                    <span className="text-brand-muted block">Payment Status</span>
                    <VendorStatusBadge status={paymentData?.paymentStatus || order.paymentStatus} />
                  </div>
                </div>

                {Array.isArray(paymentData?.attempts) && paymentData.attempts.length > 0 ? (
                  <div className="overflow-x-auto border border-brand-border rounded-lg">
                    <table className="w-full text-left border-collapse">
                      <thead>
                        <tr className="bg-brand-light/40 border-b border-brand-border text-brand-primary">
                          <th className="px-3 py-2 font-bold uppercase">Date</th>
                          <th className="px-3 py-2 font-bold uppercase">Customer</th>
                          <th className="px-3 py-2 font-bold uppercase">UTR</th>
                          <th className="px-3 py-2 font-bold uppercase">Method</th>
                          <th className="px-3 py-2 font-bold uppercase text-right">Amount</th>
                          <th className="px-3 py-2 font-bold uppercase">Status</th>
                          <th className="px-3 py-2 font-bold uppercase text-right">Actions</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-brand-border">
                        {paymentData.attempts.map((att) => (
                          <tr key={att.id}>
                            <td className="px-3 py-2 text-brand-muted whitespace-nowrap">
                              {formatDate(att.submittedAt || att.transactionDate)}
                            </td>
                            <td className="px-3 py-2 font-medium text-brand-text">
                              {order.customerName || 'Customer'}
                            </td>
                            <td className="px-3 py-2 font-mono text-brand-text">
                              {att.transactionReference || '—'}
                            </td>
                            <td className="px-3 py-2">{att.paymentMethod}</td>
                            <td className="px-3 py-2 text-right font-bold text-brand-text">
                              {formatCurrency(att.amount ?? 0)}
                            </td>
                            <td className="px-3 py-2">
                              <VendorStatusBadge status={att.attemptStatus} />
                              {att.attemptStatus === 'Rejected' && att.rejectionReason && (
                                <span className="block text-[10px] text-red-600 mt-0.5">{att.rejectionReason}</span>
                              )}
                            </td>
                            <td className="px-3 py-2 text-right whitespace-nowrap">
                              {att.attemptStatus === 'Pending Verification' ? (
                                <div className="inline-flex items-center gap-1.5">
                                  <button
                                    type="button"
                                    disabled={Boolean(actionAttemptId)}
                                    onClick={() => setConfirmVerifyAttempt(att)}
                                    className="px-2.5 py-1 rounded-md bg-emerald-600 text-white font-semibold hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                                  >
                                    Verify
                                  </button>
                                  <button
                                    type="button"
                                    disabled={Boolean(actionAttemptId)}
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
                                <span className="text-brand-muted">—</span>
                              )}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                ) : (
                  <div className="text-brand-muted py-1">No UTR payment attempts submitted yet.</div>
                )}

                {confirmVerifyAttempt && (
                  <div className="p-3 rounded-lg bg-emerald-50 border border-emerald-200 flex flex-wrap items-center justify-between gap-2">
                    <span className="text-emerald-900 font-medium">
                      Confirm verifying UTR <strong>{confirmVerifyAttempt.transactionReference}</strong> for{' '}
                      <strong>{formatCurrency(confirmVerifyAttempt.amount)}</strong>?
                    </span>
                    <div className="flex items-center gap-2">
                      <button
                        type="button"
                        disabled={Boolean(actionAttemptId)}
                        onClick={() => handleVerifyAttempt(confirmVerifyAttempt)}
                        className="px-3 py-1 rounded-md bg-emerald-700 text-white font-semibold hover:bg-emerald-800 disabled:opacity-50 cursor-pointer"
                      >
                        {actionAttemptId === confirmVerifyAttempt.id ? 'Verifying...' : 'Confirm Verify'}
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
                      Reject UTR <strong>{rejectAttempt.transactionReference}</strong> ({formatCurrency(rejectAttempt.amount)})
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
                        {actionAttemptId === rejectAttempt.id ? 'Rejecting...' : 'Confirm Reject'}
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

        {/* Ordered Line Items Breakdown (when returned by backend) */}
        {Array.isArray(order.items) && order.items.length > 0 && (
          <div className="rounded-xl border border-brand-border overflow-hidden text-xs">
            <div className="px-4 py-2.5 bg-brand-background/70 border-b border-brand-border font-bold text-brand-text">
              Ordered Items ({order.items.length})
            </div>
            <div className="overflow-x-auto">
              <table className="w-full text-left border-collapse">
                <thead>
                  <tr className="bg-brand-light/40 border-b border-brand-border text-brand-primary">
                    <th className="px-3.5 py-2 font-bold uppercase">Product</th>
                    <th className="px-3.5 py-2 font-bold uppercase">Batch</th>
                    <th className="px-3.5 py-2 font-bold uppercase text-right">Qty</th>
                    <th className="px-3.5 py-2 font-bold uppercase text-right">Unit Price</th>
                    <th className="px-3.5 py-2 font-bold uppercase text-right">Line Total</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-brand-border">
                  {order.items.map((item, idx) => (
                    <tr key={item.id || idx}>
                      <td className="px-3.5 py-2 font-semibold text-brand-text">
                        {item.productName}
                      </td>
                      <td className="px-3.5 py-2 font-mono text-brand-muted">
                        {item.batchCode || item.batchNumber || '—'}
                      </td>
                      <td className="px-3.5 py-2 text-right font-medium">
                        {item.quantity ?? item.sellingQuantity} {item.unit || order.unit}
                      </td>
                      <td className="px-3.5 py-2 text-right">
                        {formatCurrency(item.pricePerUnit ?? item.unitPrice ?? 0)}
                      </td>
                      <td className="px-3.5 py-2 text-right font-bold text-brand-primary">
                        {formatCurrency(item.lineTotal ?? item.subtotal ?? 0)}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        )}
      </div>
    </VendorModal>
  );
}

