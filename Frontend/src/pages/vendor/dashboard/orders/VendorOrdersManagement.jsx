import { useState, useEffect, useCallback, useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import dayjs from 'dayjs';
import {
  ClipboardList,
  Clock,
  CheckCircle2,
  XCircle,
  Eye,
  RefreshCw,
  AlertCircle,
  Loader2,
  Package,
  Search,
  ExternalLink,
  User,
} from 'lucide-react';
import { toast } from 'sonner';
import { useVendor } from '../../../../hooks/useVendor';
import { useDebounce } from '../../../../hooks/useDebounce';
import VendorStatusBadge from '../../VendorStatusBadge';
import VendorLoading from '../../VendorLoading';
import VendorEmptyState from '../../VendorEmptyState';
import VendorOrderDetailsModal from './VendorOrderDetailsModal';
import VendorOrderRejectModal from './VendorOrderRejectModal';
import { formatCurrency, maskMobileNumber } from '../../../../utils/formatCurrency';
import { formatDate } from '../../../../utils/formatDate';
import {
  fetchVendorOrdersStrict,
  acceptVendorOrderApi,
  rejectVendorOrderApi,
  partitionVendorOrders,
  getOrderAcceptanceInfo,
  getOrderRejectionInfo,
  resolveBackendOrderId,
} from '../../../../services/vendorOrdersService';

const CATEGORY_TABS = [
  {
    id: 'new',
    label: 'New Orders',
    description: 'Pending Vendor action (New / Confirmed)',
    emptyTitle: 'No new orders available.',
    emptyDescription:
      'Customer orders awaiting confirmation or acceptance into fulfilment will appear here.',
    icon: Clock,
  },
  {
    id: 'accepted',
    label: 'Accepted Orders',
    description: 'Accepted into fulfilment (Processing – Completed)',
    emptyTitle: 'No accepted orders available.',
    emptyDescription:
      'Orders accepted by you into fulfilment will appear here with their latest status.',
    icon: CheckCircle2,
  },
  {
    id: 'rejected',
    label: 'Rejected Orders',
    description: 'Rejected / Cancelled orders with saved reason',
    emptyTitle: 'No rejected orders available.',
    emptyDescription:
      'Orders rejected or cancelled will appear here along with the recorded backend reason.',
    icon: XCircle,
  },
];

function formatOrderTimestamp(order) {
  if (order?.createdAt) {
    const parsed = dayjs(order.createdAt);
    if (parsed.isValid()) return parsed.format('DD MMM YYYY, hh:mm A');
  }
  return formatDate(order?.orderDate);
}

function formatCompactTimestamp(value) {
  if (!value) return '';
  const parsed = dayjs(value);
  if (!parsed.isValid()) return String(value);
  return parsed.format('DD MMM YYYY, hh:mm A');
}

export function VendorOrdersManagement({ externalRefreshSignal = 0 }) {
  const navigate = useNavigate();
  const { refreshVendorPortalData } = useVendor();

  const [orders, setOrders] = useState([]);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState('');

  const [activeCategory, setActiveCategory] = useState('new');
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);

  // Per-order loading guard so only the selected order's buttons disable
  const [processingOrderKey, setProcessingOrderKey] = useState(null);

  // Order Details Modal state
  const [detailsTarget, setDetailsTarget] = useState(null);

  // Reject Order Modal state
  const [rejectTarget, setRejectTarget] = useState(null);
  const [rejectSubmitting, setRejectSubmitting] = useState(false);
  const [rejectApiError, setRejectApiError] = useState('');

  const loadOrders = useCallback(async ({ silent = false } = {}) => {
    if (silent) {
      setRefreshing(true);
    } else {
      setLoading(true);
    }
    setError('');

    try {
      const result = await fetchVendorOrdersStrict({ pageSize: 200 });
      setOrders(result.items);
    } catch (err) {
      setError(err?.message || 'Failed to load customer orders from server.');
    } finally {
      setLoading(false);
      setRefreshing(false);
    }
  }, []);

  useEffect(() => {
    loadOrders({ silent: false });
  }, [loadOrders]);

  useEffect(() => {
    if (externalRefreshSignal > 0) {
      loadOrders({ silent: true });
    }
  }, [externalRefreshSignal, loadOrders]);

  const { newOrders, acceptedOrders, rejectedOrders } = useMemo(
    () => partitionVendorOrders(orders),
    [orders]
  );

  const categoryCounts = useMemo(
    () => ({
      new: newOrders.length,
      accepted: acceptedOrders.length,
      rejected: rejectedOrders.length,
    }),
    [newOrders.length, acceptedOrders.length, rejectedOrders.length]
  );

  const visibleOrders = useMemo(() => {
    const source =
      activeCategory === 'new'
        ? newOrders
        : activeCategory === 'accepted'
        ? acceptedOrders
        : rejectedOrders;

    const q = debouncedSearch.trim().toLowerCase();
    if (!q) return source;

    return source.filter((order) =>
      [
        order.orderCode,
        order.id,
        order.salesCode,
        order.customerName,
        order.businessName,
        order.product,
        order.orderStatus,
        order.cancelReason,
      ]
        .filter(Boolean)
        .some((field) => String(field).toLowerCase().includes(q))
    );
  }, [activeCategory, newOrders, acceptedOrders, rejectedOrders, debouncedSearch]);

  const activeTabConfig =
    CATEGORY_TABS.find((t) => t.id === activeCategory) || CATEGORY_TABS[0];

  const handleAcceptOrder = async (order) => {
    if (!order) return;
    const orderKey = resolveBackendOrderId(order);
    if (!orderKey || processingOrderKey === orderKey) return;

    setProcessingOrderKey(orderKey);
    try {
      const updated = await acceptVendorOrderApi(order);
      if (!updated) {
        throw new Error('Server did not confirm order acceptance.');
      }

      toast.success(
        `Order ${updated.orderCode || order.id} accepted (Status: ${updated.orderStatus}).`
      );

      // Refresh strictly from backend after confirmation
      await loadOrders({ silent: true });
      if (typeof refreshVendorPortalData === 'function') {
        refreshVendorPortalData(false);
      }

      if (detailsTarget && resolveBackendOrderId(detailsTarget) === orderKey) {
        setDetailsTarget(updated);
      }
    } catch (err) {
      toast.error(err?.message || `Failed to accept order ${order.orderCode || order.id}.`);
    } finally {
      setProcessingOrderKey(null);
    }
  };

  const handleOpenRejectModal = (order) => {
    if (!order) return;
    setRejectApiError('');
    setRejectTarget(order);
  };

  const handleConfirmReject = async (order, reason) => {
    if (!order || rejectSubmitting) return;
    const orderKey = resolveBackendOrderId(order);

    setRejectSubmitting(true);
    setProcessingOrderKey(orderKey);
    setRejectApiError('');

    try {
      const updated = await rejectVendorOrderApi(order, reason);
      if (!updated) {
        throw new Error('Server did not confirm order rejection.');
      }

      toast.success(
        `Order ${updated.orderCode || order.id} rejected (Status: ${updated.orderStatus}).`
      );
      setRejectTarget(null);

      // Refresh strictly from backend after confirmation
      await loadOrders({ silent: true });
      if (typeof refreshVendorPortalData === 'function') {
        refreshVendorPortalData(false);
      }

      if (detailsTarget && resolveBackendOrderId(detailsTarget) === orderKey) {
        setDetailsTarget(updated);
      }
    } catch (err) {
      const msg = err?.message || `Failed to reject order ${order.orderCode || order.id}.`;
      setRejectApiError(msg);
      toast.error(msg);
    } finally {
      setRejectSubmitting(false);
      setProcessingOrderKey(null);
    }
  };

  const handleOpenDetails = (order) => {
    setDetailsTarget(order);
  };

  return (
    <section
      aria-labelledby="vendor-orders-management-heading"
      className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-xs space-y-5"
    >
      {/* Header Row */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div className="flex items-center gap-3.5">
          <div className="w-10 h-10 min-w-[2.5rem] min-h-[2.5rem] rounded-xl bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/25 flex items-center justify-center shrink-0">
            <ClipboardList className="w-5 h-5 stroke-[2] shrink-0" />
          </div>
          <div>
            <h3
              id="vendor-orders-management-heading"
              className="text-base font-bold text-[#0F766E] leading-snug"
            >
              Vendor Order Management
            </h3>
            <p className="text-xs text-[#64748B] mt-0.5">
              Review incoming customer orders, accept verified orders into fulfilment, or reject with reason
            </p>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={() => loadOrders({ silent: orders.length > 0 })}
            disabled={loading || refreshing}
            className="inline-flex items-center justify-center gap-1.5 h-9 px-3.5 rounded-xl text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white disabled:opacity-60 transition-all duration-200 cursor-pointer shrink-0"
          >
            <RefreshCw
              className={`w-3.5 h-3.5 shrink-0 ${refreshing ? 'animate-spin' : ''}`}
            />
            <span>{refreshing ? 'Syncing...' : 'Refresh Orders'}</span>
          </button>

          <button
            type="button"
            onClick={() => navigate('/vendor/orders')}
            className="inline-flex items-center justify-center gap-1.5 h-9 px-3.5 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-[#F8FAFC] text-[#0F172A] hover:border-[#14B8A6] hover:text-[#0F766E] transition-all duration-200 cursor-pointer shrink-0"
          >
            <span>Full Orders Pipeline</span>
            <ExternalLink className="w-3.5 h-3.5 shrink-0" />
          </button>
        </div>
      </div>

      {/* Category Summary Selector Cards (3 Separated Categories) */}
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
        {CATEGORY_TABS.map((tab) => {
          const Icon = tab.icon;
          const isActive = activeCategory === tab.id;
          const count = categoryCounts[tab.id] || 0;

          const activeColors =
            tab.id === 'rejected'
              ? 'bg-[#FEF2F2] border-[#DC2626] text-[#991B1B] shadow-xs'
              : 'bg-[#CCFBF1]/70 border-[#0F766E] text-[#0F766E] shadow-xs';

          const badgeColors =
            tab.id === 'rejected'
              ? isActive
                ? 'bg-[#DC2626] text-white'
                : 'bg-[#FEE2E2] text-[#DC2626]'
              : isActive
              ? 'bg-[#0F766E] text-white'
              : 'bg-[#CCFBF1] text-[#0F766E]';

          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => setActiveCategory(tab.id)}
              aria-pressed={isActive}
              className={`text-left p-4 rounded-xl border transition-all duration-150 cursor-pointer flex items-start justify-between gap-3 ${
                isActive
                  ? activeColors
                  : 'bg-[#F8FAFC] border-[#E2E8F0] text-[#0F172A] hover:border-[#14B8A6]/60 hover:bg-[#F5FAF8]'
              }`}
            >
              <div className="min-w-0">
                <div className="flex items-center gap-2">
                  <Icon
                    className={`w-4 h-4 shrink-0 ${
                      tab.id === 'rejected'
                        ? 'text-[#DC2626]'
                        : isActive
                        ? 'text-[#0F766E]'
                        : 'text-[#14B8A6]'
                    }`}
                  />
                  <span className="text-sm font-bold truncate">{tab.label}</span>
                </div>
                <p className="text-[11px] text-[#64748B] mt-1 leading-snug">
                  {tab.description}
                </p>
              </div>
              <span
                className={`px-2.5 py-1 rounded-full text-xs font-extrabold shrink-0 ${badgeColors}`}
              >
                {count}
              </span>
            </button>
          );
        })}
      </div>

      {/* Search & Category Meta Bar */}
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 pt-1">
        <div className="relative w-full sm:w-80">
          <Search className="w-4 h-4 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder={`Search ${activeTabConfig.label.toLowerCase()} by ID, customer, product...`}
            className="w-full pl-9 pr-3.5 py-2 text-xs rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] text-[#0F172A] placeholder:text-[#94A3B8] focus:bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/25 focus:border-[#0F766E]"
          />
        </div>
        <div className="text-xs text-[#64748B]">
          Showing <strong className="text-[#0F172A]">{visibleOrders.length}</strong> of{' '}
          <strong className="text-[#0F172A]">{categoryCounts[activeCategory] || 0}</strong>{' '}
          {activeTabConfig.label.toLowerCase()}
        </div>
      </div>

      {/* Error State with Retry */}
      {error && (
        <div
          role="alert"
          className="p-4 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/25 text-xs text-[#DC2626] flex flex-col sm:flex-row sm:items-center justify-between gap-3"
        >
          <span className="inline-flex items-center gap-2 font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0" />
            <span>{error}</span>
          </span>
          <button
            type="button"
            onClick={() => loadOrders({ silent: false })}
            className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-lg bg-white border border-[#DC2626]/30 text-[#DC2626] font-bold hover:bg-red-50 cursor-pointer shrink-0"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Retry</span>
          </button>
        </div>
      )}

      {/* Loading Skeleton */}
      {loading ? (
        <VendorLoading label="Loading customer orders from server..." rows={4} />
      ) : visibleOrders.length === 0 ? (
        <VendorEmptyState
          icon={activeTabConfig.icon}
          title={
            debouncedSearch.trim()
              ? `No matching ${activeTabConfig.label.toLowerCase()} found`
              : activeTabConfig.emptyTitle
          }
          description={
            debouncedSearch.trim()
              ? 'Try clearing your search term to see all orders in this category.'
              : activeTabConfig.emptyDescription
          }
          actionLabel={debouncedSearch.trim() ? 'Clear Search' : ''}
          onAction={debouncedSearch.trim() ? () => setSearchQuery('') : null}
        />
      ) : (
        <>
          {/* Desktop Table View */}
          <div className="hidden lg:block overflow-x-auto rounded-xl border border-[#E2E8F0]">
            <table className="w-full text-left border-collapse text-xs">
              <thead>
                <tr className="bg-[#CCFBF1]/45 border-b border-[#E2E8F0] text-[#0F766E]">
                  <th className="px-4 py-3 font-bold">Order ID &amp; Date</th>
                  <th className="px-4 py-3 font-bold">Customer</th>
                  <th className="px-4 py-3 font-bold">Product &amp; Batch</th>
                  <th className="px-4 py-3 font-bold text-right">Qty &amp; Unit</th>
                  <th className="px-4 py-3 font-bold text-right">Unit Price</th>
                  <th className="px-4 py-3 font-bold text-right">Total Amount</th>
                  <th className="px-4 py-3 font-bold">Status</th>
                  {activeCategory === 'accepted' && (
                    <th className="px-4 py-3 font-bold">Acceptance Info</th>
                  )}
                  {activeCategory === 'rejected' && (
                    <th className="px-4 py-3 font-bold">Rejection Reason</th>
                  )}
                  <th className="px-4 py-3 font-bold text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0] bg-white">
                {visibleOrders.map((order) => {
                  const orderKey = resolveBackendOrderId(order);
                  const isBusy = processingOrderKey === orderKey;
                  const acceptanceInfo =
                    activeCategory === 'accepted' ? getOrderAcceptanceInfo(order) : null;
                  const rejectionInfo =
                    activeCategory === 'rejected' ? getOrderRejectionInfo(order) : null;
                  const firstBatch = (order.batchReferences || [])[0] || '';

                  return (
                    <tr
                      key={order.rawId || order.id}
                      className="hover:bg-[#F5FAF8]/70 transition-colors"
                    >
                      {/* Order ID & Date */}
                      <td className="px-4 py-3 align-top whitespace-nowrap">
                        <span className="font-bold text-[#0F766E] block">
                          {order.orderCode || order.id}
                        </span>
                        {order.salesCode && (
                          <span className="text-[11px] font-mono text-[#64748B] block">
                            {order.salesCode}
                          </span>
                        )}
                        <span className="text-[11px] text-[#64748B] block mt-0.5">
                          {formatOrderTimestamp(order)}
                        </span>
                      </td>

                      {/* Customer */}
                      <td className="px-4 py-3 align-top">
                        <span className="font-semibold text-[#0F172A] block">
                          {order.customerName || '—'}
                        </span>
                        {order.businessName && (
                          <span className="text-[11px] text-[#64748B] block">
                            {order.businessName}
                          </span>
                        )}
                        {order.mobileNumber && (
                          <span className="text-[11px] text-[#64748B] block">
                            {maskMobileNumber(order.mobileNumber)}
                          </span>
                        )}
                      </td>

                      {/* Product */}
                      <td className="px-4 py-3 align-top">
                        <div className="flex items-start gap-2">
                          <span className="w-7 h-7 rounded-lg bg-[#CCFBF1]/60 text-[#0F766E] flex items-center justify-center shrink-0 mt-0.5">
                            <Package className="w-3.5 h-3.5" />
                          </span>
                          <div>
                            <span className="font-semibold text-[#0F172A] block">
                              {order.product || '—'}
                            </span>
                            {firstBatch && (
                              <span className="text-[11px] font-mono text-[#0F766E] block">
                                {firstBatch}
                              </span>
                            )}
                          </div>
                        </div>
                      </td>

                      {/* Quantity & Unit */}
                      <td className="px-4 py-3 align-top text-right whitespace-nowrap">
                        <span className="font-bold text-[#0F172A]">{order.quantity}</span>{' '}
                        <span className="text-[#64748B]">{order.unit}</span>
                      </td>

                      {/* Unit Price */}
                      <td className="px-4 py-3 align-top text-right whitespace-nowrap font-medium text-[#0F172A]">
                        {formatCurrency(order.price)}
                      </td>

                      {/* Authoritative Total Amount */}
                      <td className="px-4 py-3 align-top text-right whitespace-nowrap font-extrabold text-[#0F766E]">
                        {formatCurrency(order.totalAmount)}
                      </td>

                      {/* Status */}
                      <td className="px-4 py-3 align-top whitespace-nowrap">
                        <div className="flex flex-col items-start gap-1">
                          <VendorStatusBadge status={order.orderStatus} size="xs" />
                          {activeCategory === 'new' && order.otpStatus && (
                            <span className="text-[10px] text-[#64748B]">
                              OTP: <strong className="text-[#0F172A]">{order.otpStatus}</strong>
                            </span>
                          )}
                        </div>
                      </td>

                      {/* Acceptance Info column */}
                      {activeCategory === 'accepted' && (
                        <td className="px-4 py-3 align-top text-[11px] text-[#64748B] max-w-[180px]">
                          {acceptanceInfo?.timestamp ? (
                            <span className="block font-medium text-[#0F172A]">
                              {formatCompactTimestamp(acceptanceInfo.timestamp)}
                            </span>
                          ) : (
                            <span>—</span>
                          )}
                        </td>
                      )}

                      {/* Rejection Reason column */}
                      {activeCategory === 'rejected' && (
                        <td className="px-4 py-3 align-top text-[11px] max-w-[220px]">
                          <span className="text-[#991B1B] font-medium block break-words">
                            {rejectionInfo?.reason || 'No reason recorded by server'}
                          </span>
                        </td>
                      )}

                      {/* Actions */}
                      <td className="px-4 py-3 align-top text-right whitespace-nowrap">
                        <div className="inline-flex items-center justify-end gap-1.5">
                          {activeCategory === 'new' && (
                            <>
                              <button
                                type="button"
                                disabled={isBusy}
                                onClick={() => handleAcceptOrder(order)}
                                className="h-8 inline-flex items-center gap-1 px-2.5 rounded-lg text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-60 disabled:cursor-not-allowed transition-colors cursor-pointer"
                              >
                                {isBusy && !rejectSubmitting ? (
                                  <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                                ) : (
                                  <CheckCircle2 className="w-3.5 h-3.5 shrink-0" />
                                )}
                                <span>Accept</span>
                              </button>

                              <button
                                type="button"
                                disabled={isBusy}
                                onClick={() => handleOpenRejectModal(order)}
                                className="h-8 inline-flex items-center gap-1 px-2.5 rounded-lg text-xs font-bold border border-[#DC2626]/30 bg-[#FEF2F2] text-[#DC2626] hover:bg-[#FEE2E2] disabled:opacity-60 disabled:cursor-not-allowed transition-colors cursor-pointer"
                              >
                                <XCircle className="w-3.5 h-3.5 shrink-0" />
                                <span>Reject</span>
                              </button>
                            </>
                          )}

                          <button
                            type="button"
                            onClick={() => handleOpenDetails(order)}
                            className="h-8 inline-flex items-center gap-1 px-2.5 rounded-lg text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                          >
                            <Eye className="w-3.5 h-3.5 shrink-0" />
                            <span>View Details</span>
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>

          {/* Mobile & Tablet Card View */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4 lg:hidden">
            {visibleOrders.map((order) => {
              const orderKey = resolveBackendOrderId(order);
              const isBusy = processingOrderKey === orderKey;
              const acceptanceInfo =
                activeCategory === 'accepted' ? getOrderAcceptanceInfo(order) : null;
              const rejectionInfo =
                activeCategory === 'rejected' ? getOrderRejectionInfo(order) : null;
              const firstBatch = (order.batchReferences || [])[0] || '';

              return (
                <div
                  key={order.rawId || order.id}
                  className="rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]/60 p-4 flex flex-col justify-between gap-3"
                >
                  <div className="space-y-3">
                    <div className="flex items-start justify-between gap-2">
                      <div>
                        <span className="text-sm font-bold text-[#0F766E] block">
                          {order.orderCode || order.id}
                        </span>
                        <span className="text-[11px] text-[#64748B]">
                          {formatOrderTimestamp(order)}
                        </span>
                      </div>
                      <VendorStatusBadge status={order.orderStatus} size="xs" />
                    </div>

                    <div className="grid grid-cols-2 gap-2.5 text-xs pt-2 border-t border-[#E2E8F0]">
                      <div>
                        <span className="text-[11px] text-[#64748B] flex items-center gap-1">
                          <User className="w-3 h-3" /> Customer
                        </span>
                        <span className="font-semibold text-[#0F172A] block">
                          {order.customerName || '—'}
                        </span>
                        {order.mobileNumber && (
                          <span className="text-[11px] text-[#64748B]">
                            {maskMobileNumber(order.mobileNumber)}
                          </span>
                        )}
                      </div>
                      <div>
                        <span className="text-[11px] text-[#64748B] flex items-center gap-1">
                          <Package className="w-3 h-3" /> Product
                        </span>
                        <span className="font-semibold text-[#0F172A] block">
                          {order.product || '—'}
                        </span>
                        {firstBatch && (
                          <span className="text-[10px] font-mono text-[#0F766E]">
                            {firstBatch}
                          </span>
                        )}
                      </div>
                    </div>

                    <div className="grid grid-cols-3 gap-2 text-xs pt-2 border-t border-[#E2E8F0]">
                      <div>
                        <span className="text-[11px] text-[#64748B] block">Quantity</span>
                        <strong className="text-[#0F172A]">
                          {order.quantity} {order.unit}
                        </strong>
                      </div>
                      <div>
                        <span className="text-[11px] text-[#64748B] block">Unit Price</span>
                        <strong className="text-[#0F172A]">
                          {formatCurrency(order.price)}
                        </strong>
                      </div>
                      <div>
                        <span className="text-[11px] text-[#64748B] block">Total</span>
                        <strong className="text-[#0F766E]">
                          {formatCurrency(order.totalAmount)}
                        </strong>
                      </div>
                    </div>

                    {activeCategory === 'accepted' && acceptanceInfo?.timestamp && (
                      <div className="px-3 py-2 rounded-lg bg-[#CCFBF1]/45 border border-[#14B8A6]/25 text-[11px] text-[#0F766E]">
                        Accepted: <strong>{formatCompactTimestamp(acceptanceInfo.timestamp)}</strong>
                      </div>
                    )}

                    {activeCategory === 'rejected' && (
                      <div className="px-3 py-2 rounded-lg bg-[#FEF2F2] border border-[#DC2626]/20 text-[11px] text-[#991B1B]">
                        <strong>Reason:</strong>{' '}
                        {rejectionInfo?.reason || 'No reason recorded by server'}
                      </div>
                    )}
                  </div>

                  <div className="flex flex-wrap items-center gap-2 pt-2.5 border-t border-[#E2E8F0]">
                    {activeCategory === 'new' && (
                      <>
                        <button
                          type="button"
                          disabled={isBusy}
                          onClick={() => handleAcceptOrder(order)}
                          className="flex-1 h-8 inline-flex items-center justify-center gap-1 px-3 rounded-lg text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-60 transition-colors cursor-pointer"
                        >
                          {isBusy && !rejectSubmitting ? (
                            <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                          ) : (
                            <CheckCircle2 className="w-3.5 h-3.5 shrink-0" />
                          )}
                          <span>Accept</span>
                        </button>
                        <button
                          type="button"
                          disabled={isBusy}
                          onClick={() => handleOpenRejectModal(order)}
                          className="flex-1 h-8 inline-flex items-center justify-center gap-1 px-3 rounded-lg text-xs font-bold border border-[#DC2626]/30 bg-[#FEF2F2] text-[#DC2626] hover:bg-[#FEE2E2] disabled:opacity-60 transition-colors cursor-pointer"
                        >
                          <XCircle className="w-3.5 h-3.5 shrink-0" />
                          <span>Reject</span>
                        </button>
                      </>
                    )}
                    <button
                      type="button"
                      onClick={() => handleOpenDetails(order)}
                      className={`${
                        activeCategory === 'new' ? 'w-full' : 'flex-1'
                      } h-8 inline-flex items-center justify-center gap-1.5 px-3 rounded-lg text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer`}
                    >
                      <Eye className="w-3.5 h-3.5 shrink-0" />
                      <span>View Details</span>
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </>
      )}

      {/* Order Details Modal */}
      <VendorOrderDetailsModal
        orderId={detailsTarget ? resolveBackendOrderId(detailsTarget) : null}
        initialOrder={detailsTarget}
        isOpen={Boolean(detailsTarget)}
        onClose={() => setDetailsTarget(null)}
        onAcceptOrder={handleAcceptOrder}
        onOpenRejectModal={handleOpenRejectModal}
        isActionPending={
          Boolean(detailsTarget) &&
          processingOrderKey === resolveBackendOrderId(detailsTarget)
        }
      />

      {/* Reject Order Confirmation Modal */}
      <VendorOrderRejectModal
        order={rejectTarget}
        isOpen={Boolean(rejectTarget)}
        onClose={() => {
          if (!rejectSubmitting) {
            setRejectTarget(null);
            setRejectApiError('');
          }
        }}
        onConfirmReject={handleConfirmReject}
        isSubmitting={rejectSubmitting}
        apiError={rejectApiError}
      />
    </section>
  );
}

export default VendorOrdersManagement;
