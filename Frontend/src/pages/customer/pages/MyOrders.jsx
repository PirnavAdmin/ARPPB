import { useState, useMemo, useEffect, useRef, useCallback } from 'react';
import dayjs from 'dayjs';
import { RateReviewDrawer } from '../../../components/reviews/RateReviewDrawer';
import {
  Truck,
  Package,
  Clock,
  CheckCircle2,
  XCircle,
  Eye,
  Star,
  AlertCircle,
  RefreshCw,
  Loader2,
  Download,
  ChevronDown,
} from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import { CUSTOMER_ORDER_STATUSES } from '../data/customerData';
import { resolveProductImage } from '../data/productImageResolver';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CompactOrderId from '../components/CompactOrderId';
import CustomerPagination from '../components/CustomerPagination';
import CustomerStatusBadge from '../components/CustomerStatusBadge';
import CustomerOrderDetailsModal from '../components/CustomerOrderDetailsModal';
import CustomerInvoicePreviewModal from '../components/CustomerInvoicePreviewModal';
import {
  buildBulkInvoiceZipFilename,
  buildSafeInvoiceFilename,
  enrichOrderWithPaymentsForInvoice,
  enrichOrdersWithConcurrency,
} from '../utils/customerInvoiceHelper';
import { fetchCustomerOrderById } from '../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../data/customerDtoAdapter';
import CentralizedTransactionsPanel from '../../../components/shared/transactions/CentralizedTransactionsPanel';

// Display-only quantity unit abbreviation; does not modify underlying values or payloads.
function formatCompactOrderQty(quantity, unit = '') {
  const qtyText = quantity ?? 0;
  const rawUnit = String(unit || '').trim();
  if (!rawUnit) return String(qtyText);

  const norm = rawUnit.toLowerCase().replace(/[^a-z]/g, '');
  if (norm === 'kg' || norm === 'kgs' || norm === 'kilogram' || norm === 'kilograms' || norm === 'kilogramskg' || norm === 'kilogramkg') {
    return `${qtyText} kg`;
  }
  if (norm === 'qtl' || norm === 'qtls' || norm === 'quintal' || norm === 'quintals') {
    return `${qtyText} qtl`;
  }
  if (norm === 'g' || norm === 'gm' || norm === 'gms' || norm === 'gram' || norm === 'grams') {
    return `${qtyText} g`;
  }
  if (norm === 'ton' || norm === 'tons' || norm === 'tonne' || norm === 'tonnes' || norm === 'metricton' || norm === 'metrictons' || norm === 'mt') {
    return `${qtyText} MT`;
  }
  if (norm === 'bag' || norm === 'bags') {
    return `${qtyText} ${Number(quantity) === 1 ? 'bag' : 'bags'}`;
  }
  if (norm === 'litre' || norm === 'litres' || norm === 'liter' || norm === 'liters' || norm === 'ltr' || norm === 'l') {
    return `${qtyText} L`;
  }
  return `${qtyText} ${rawUnit}`;
}

export function MyOrders() {
  const {
    orders,
    categories,
    ordersLoading,
    ordersError,
    loadOrders,
    profile,
  } = useCustomer();

  const [activeTab, setActiveTab] = useState('All Orders');
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);
  const [categoryFilter, setCategoryFilter] = useState('All');
  const [datePreset, setDatePreset] = useState('all');
  const [notificationRecord, setNotificationRecord] = useState(
    () => new URLSearchParams(window.location.search).get('notificationRecord')
  );

  const [selectedOrderId, setSelectedOrderId] = useState(null);
  const [reviewOrderItem, setReviewOrderItem] = useState(null);
  const [downloadingInvoiceId, setDownloadingInvoiceId] = useState(null);
  const [isDownloadingBulk, setIsDownloadingBulk] = useState(false);
  const [viewMode, setViewMode] = useState('orders'); // 'orders' | 'centralized'
  const [invoicePreviewOrder, setInvoicePreviewOrder] = useState(null);
  const [downloadingPdfOrder, setDownloadingPdfOrder] = useState(null);

  const waitForOffscreenRender = () =>
    new Promise((resolve) => {
      requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(resolve, 120)));
    });

  const loadFreshOrderForInvoice = async (row) => {
    const lookupKey = row?.orderId || row?.id;
    let merged = row;
    if (lookupKey) {
      try {
        const dto = await fetchCustomerOrderById(lookupKey);
        if (dto) {
          const mapped = mapBackendOrderToUiOrder(dto);
          merged = {
            ...row,
            ...mapped,
            displayOrderId: mapped?.displayOrderId || row?.displayOrderId || null,
            items:
              Array.isArray(mapped?.items) && mapped.items.length > 0
                ? mapped.items
                : row?.items || [],
          };
        }
      } catch {
        // Fall back to current row data if authoritative order refresh fails
      }
    }
    return enrichOrderWithPaymentsForInvoice(merged);
  };

  const handleViewInvoice = async (order) => {
    if (!order) return;
    setInvoicePreviewOrder(order);
    const freshOrder = await loadFreshOrderForInvoice(order);
    setInvoicePreviewOrder((prev) => (prev?.id === order.id ? freshOrder : prev));
  };

  const handleDownloadInvoice = async (row) => {
    const orderCode = row?.orderId || row?.id;
    if (!orderCode || downloadingInvoiceId || isDownloadingBulk) return;
    setDownloadingInvoiceId(row.id);
    try {
      const freshOrder = await loadFreshOrderForInvoice(row);
      const { exportInvoiceElementToPdf } = await import('../utils/customerInvoicePdf');
      if (invoicePreviewOrder?.id === row.id) {
        setInvoicePreviewOrder(freshOrder);
        await waitForOffscreenRender();
        const el = document.getElementById('arppb-invoice-body');
        await exportInvoiceElementToPdf(el, buildSafeInvoiceFilename(freshOrder.displayOrderId || freshOrder.orderId || orderCode));
      } else {
        setDownloadingPdfOrder(freshOrder);
        await waitForOffscreenRender();
        const el = document.getElementById('arppb-invoice-offscreen-body');
        await exportInvoiceElementToPdf(el, buildSafeInvoiceFilename(freshOrder.displayOrderId || freshOrder.orderId || orderCode));
      }
    } catch (err) {
      console.error('Failed to download invoice:', err);
    } finally {
      setDownloadingPdfOrder(null);
      setDownloadingInvoiceId(null);
    }
  };

  const handleDownloadAllInvoices = async () => {
    if (isDownloadingBulk || downloadingInvoiceId) return;
    if (eligibleOrders.length === 0) {
      return;
    }
    setIsDownloadingBulk(true);
    try {
      const freshOrders = await enrichOrdersWithConcurrency(
        eligibleOrders,
        loadFreshOrderForInvoice,
        3
      );
      const entries = [];
      const { buildZipBlob, triggerBlobDownload, exportInvoiceElementToPdf } = await import('../utils/customerInvoicePdf');
      for (let i = 0; i < freshOrders.length; i += 1) {
        const freshOrder = freshOrders[i] || eligibleOrders[i];
        const orderCode = freshOrder?.orderId || eligibleOrders[i]?.orderId || eligibleOrders[i]?.id || 'ORDER';
        setDownloadingPdfOrder(freshOrder);
        await waitForOffscreenRender();
        const el = document.getElementById('arppb-invoice-offscreen-body');
        if (!el) continue;
        const displayCode = freshOrder?.displayOrderId || eligibleOrders[i]?.displayOrderId || orderCode;
        const pdfBytes = await exportInvoiceElementToPdf(el, buildSafeInvoiceFilename(displayCode), {
          save: false,
        });
        if (pdfBytes && pdfBytes.length > 0) {
          const safeCode = String(displayCode).trim().replace(/[^A-Za-z0-9_-]+/g, '_');
          entries.push({ filename: `Invoice_${safeCode}.pdf`, data: pdfBytes });
        }
      }
      if (entries.length > 0) {
        const zipBlob = buildZipBlob(entries);
        triggerBlobDownload(zipBlob, buildBulkInvoiceZipFilename());
      }
    } catch (err) {
      console.error('Failed to download invoices:', err);
    } finally {
      setDownloadingPdfOrder(null);
      setIsDownloadingBulk(false);
    }
  };

  const [selectedOrderDetail, setSelectedOrderDetail] = useState(null);
  const detailReqRef = useRef(0);

  // Always fetch latest backend order statuses when opening My Orders
  useEffect(() => {
    if (typeof loadOrders === 'function') {
      loadOrders({ force: true });
    }
  }, [loadOrders]);

  const selectedOrderFromList = useMemo(
    () => orders.find((o) => o.id === selectedOrderId) || null,
    [orders, selectedOrderId]
  );

  // Fetch authoritative order details (status, timeline, cancellationReason) from GET /api/v1/customer/orders/{id}
  useEffect(() => {
    if (!selectedOrderId) {
      setSelectedOrderDetail(null);
      return;
    }
    const reqId = ++detailReqRef.current;
    setSelectedOrderDetail(null);
    fetchCustomerOrderById(selectedOrderId)
      .then((dto) => {
        if (detailReqRef.current === reqId && dto) {
          setSelectedOrderDetail(mapBackendOrderToUiOrder(dto));
        }
      })
      .catch(() => {
        // Fall back to the list item if details endpoint fails
      });
  }, [selectedOrderId]);

  const handleOrderPaymentUpdated = useCallback(() => {
    if (typeof loadOrders === 'function') {
      loadOrders({ force: true });
    }
    if (!selectedOrderId) return;
    const reqId = ++detailReqRef.current;
    fetchCustomerOrderById(selectedOrderId)
      .then((dto) => {
        if (detailReqRef.current === reqId && dto) {
          setSelectedOrderDetail(mapBackendOrderToUiOrder(dto));
        }
      })
      .catch(() => {
        // Keep current detail state if order refresh fails
      });
  }, [selectedOrderId, loadOrders]);

  const selectedOrder = selectedOrderDetail || selectedOrderFromList;

  const tabCounts = useMemo(() => {
    const counts = { 'All Orders': orders.length };
    CUSTOMER_ORDER_STATUSES.slice(1).forEach((st) => {
      counts[st] = orders.filter((o) => o.orderStatus === st).length;
    });
    return counts;
  }, [orders]);

  const filteredOrders = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    return orders.filter((o) => {
      if (notificationRecord && ![o.id, o.orderId, o.displayOrderId, o.transactionId].some((value) => String(value || '').toLowerCase() === notificationRecord.toLowerCase())) return false;
      if (activeTab !== 'All Orders' && o.orderStatus !== activeTab) {
        return false;
      }
      if (categoryFilter !== 'All' && o.category !== categoryFilter) {
        return false;
      }
      if (
        datePreset !== 'all' &&
        !isDateInRange(o.orderDate, datePreset, '', '', dayjs().format('YYYY-MM-DD'))
      ) {
        return false;
      }
      if (q) {
        const hit = [o.id, o.transactionId, o.product, o.category, o.sellerName, o.sellerType, o.batchReference]
          .filter(Boolean)
          .some((v) => String(v).toLowerCase().includes(q));
        if (!hit) return false;
      }
      return true;
    });
  }, [orders, activeTab, categoryFilter, datePreset, debouncedSearch, notificationRecord]);

  const pagination = usePagination(filteredOrders, 8);

  const eligibleOrders = useMemo(
    () =>
      filteredOrders.filter(
        (o) => !['Cancelled', 'Rejected'].includes(o.orderStatus)
      ),
    [filteredOrders]
  );

  const handleResetFilters = () => {
    setActiveTab('All Orders');
    setSearchQuery('');
    setCategoryFilter('All');
    setDatePreset('all');
    setNotificationRecord(null);
    pagination.goToPage(1);
  };

  const handleOrderSummaryClick = (status) => {
    setViewMode('orders');
    setActiveTab(status);
    setSearchQuery('');
    setCategoryFilter('All');
    setDatePreset('all');
    setNotificationRecord(null);
    pagination.goToPage(1);
  };

  const filterConfig = [
    {
      key: 'category',
      label: 'Product Category',
      value: categoryFilter,
      onChange: (val) => {
        setCategoryFilter(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Categories', value: 'All' },
        ...categories.map((c) => ({ label: c.name, value: c.name })),
      ],
    },
    {
      key: 'datePreset',
      label: 'Order Date',
      value: datePreset,
      onChange: (val) => {
        setDatePreset(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Time', value: 'all' },
        { label: 'Today', value: 'today' },
        { label: 'Yesterday', value: 'yesterday' },
        { label: 'Last 7 Days', value: 'last7' },
        { label: 'Last 30 Days', value: 'last30' },
      ],
    },
    {
      key: 'status',
      label: 'Order Status',
      value: activeTab,
      onChange: (val) => {
        setActiveTab(val);
        pagination.goToPage(1);
      },
      options: CUSTOMER_ORDER_STATUSES.map((st) => ({
        label: st === 'All Orders' ? 'All Statuses' : st,
        value: st,
      })),
    },
  ];

  const columns = [
    {
      key: 'id',
      label: 'Order ID',
      align: 'left',
      widthClass: 'w-[10.5%]',
      sortable: true,
      render: (row) => (
        <div className="min-w-0">
          <CompactOrderId
            value={row.displayOrderId || row.id}
            truncate={false}
            className="font-bold text-[#10746F] text-[13px] tracking-tight"
          />
        </div>
      ),
    },
    {
      key: 'orderDate',
      label: 'Order Date',
      align: 'center',
      widthClass: 'w-[8.5%]',
      sortable: true,
      render: (row) => (
        <span className="text-[12.5px] font-medium text-[#111827] whitespace-nowrap">
          {formatDate(row.orderDate)}
        </span>
      ),
    },
    {
      key: 'product',
      label: 'Product & Seller',
      align: 'left',
      widthClass: 'w-[22.5%]',
      sortable: true,
      render: (row) => {
        const firstItem = Array.isArray(row.items) && row.items.length > 0 ? row.items[0] : null;
        const extraItemCount = Array.isArray(row.items) && row.items.length > 1 ? row.items.length - 1 : 0;
        const imgPayload = {
          productName: firstItem?.productName || row.product || '',
          name: firstItem?.productName || row.product || '',
          category: firstItem?.category || row.category || '',
          cropVariety: firstItem?.cropVariety || row.cropVariety || '',
          imageUrl: firstItem?.imageUrl || firstItem?.productImage || row.imageUrl || row.productImage || '',
          image: firstItem?.image || row.image || '',
        };
        const thumbSrc = resolveProductImage(imgPayload);
        const sellerType =
          row.sellerType && row.sellerType !== 'Vendor'
            ? row.sellerType
            : String(row.id || '').startsWith('FS-')
            ? 'Farmer'
            : String(row.id || '').startsWith('MM-')
            ? 'Middleman'
            : 'Vendor';
        const sellerBadgeClass =
          sellerType === 'Farmer'
            ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
            : sellerType === 'Middleman'
            ? 'bg-amber-50 text-amber-700 border border-amber-200'
            : 'bg-[#CCFBF1] text-[#10746F] border border-[#14B8A6]/25';

        return (
          <div className="flex items-center gap-2.5 min-w-0">
            <img
              src={thumbSrc}
              alt={row.product || 'Order product'}
              loading="lazy"
              decoding="async"
              onError={(e) => {
                if (e.currentTarget.dataset.fallbackApplied) return;
                e.currentTarget.dataset.fallbackApplied = '1';
                e.currentTarget.src = resolveProductImage({
                  ...imgPayload,
                  image: null,
                  imageUrl: null,
                });
              }}
              className="w-14 h-11 rounded-lg object-cover shrink-0 border border-[#E2E8F0] bg-[#F8FAF9]"
            />
            <div className="min-w-0 flex-1 leading-snug">
              <div className="flex items-center gap-1.5 min-w-0">
                <span
                  className="font-semibold text-[13px] text-[#111827] truncate"
                  title={row.product}
                >
                  {row.product}
                </span>
                {extraItemCount > 0 && (
                  <span
                    title={`${row.items.length} items in this order`}
                    className="px-1.5 py-0.5 rounded bg-[#F1F5F9] text-[#475569] text-[10px] font-semibold leading-none shrink-0"
                  >
                    +{extraItemCount} more
                  </span>
                )}
              </div>
              <div className="grid grid-cols-[85px_max-content] items-center justify-start gap-x-[6px] text-[11px] text-[#64748B] mt-0.5 min-w-0 w-fit">
                <span
                  className="truncate"
                  title={row.sellerName || 'Verified Seller'}
                >
                  {row.sellerName || 'Verified Seller'}
                </span>
                <span
                  className={`px-1.5 py-0 rounded-full text-[10px] font-bold leading-4 shrink-0 ${sellerBadgeClass}`}
                >
                  {sellerType}
                </span>
              </div>
            </div>
          </div>
        );
      },
    },
    {
      key: 'quantity',
      label: 'Qty',
      align: 'center',
      widthClass: 'w-[6%]',
      render: (row) => (
        <span
          className="text-[12.5px] font-semibold text-[#111827] whitespace-nowrap tabular-nums"
          title={`${row.quantity} ${row.unit || ''}`.trim()}
        >
          {formatCompactOrderQty(row.quantity, row.unit)}
        </span>
      ),
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'right',
      widthClass: 'w-[10.5%]',
      sortable: true,
      render: (row) => (
        <span className="text-[13px] font-bold text-[#111827] whitespace-nowrap tabular-nums">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'orderStatus',
      label: 'Order & OTP Status',
      align: 'center',
      widthClass: 'w-[13.5%]',
      render: (row) => (
        <div className="flex flex-col items-center gap-1 leading-tight">
          <CustomerStatusBadge status={row.orderStatus} size="xs" />
          {row.otpStatus && (
            <span className="text-[10.5px] font-medium text-[#64748B] whitespace-nowrap">
              OTP: <strong className="font-semibold text-[#10746F]">{row.otpStatus}</strong>
            </span>
          )}
        </div>
      ),
    },
    {
      key: 'expectedDeliveryDate',
      label: 'Expected Delivery',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-[12.5px] font-medium text-[#111827] whitespace-nowrap">
          {formatDate(row.expectedDeliveryDate)}
        </span>
      ),
    },
    {
      key: 'expectedPaymentDate',
      label: 'Payment Due',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-[12.5px] font-medium text-[#111827] whitespace-nowrap">
          {formatDate(row.expectedPaymentDate)}
        </span>
      ),
    },
    {
      key: 'actions',
      label: 'Action',
      align: 'center',
      widthClass: 'w-[10.5%]',
      render: (row) => (
        <div className="flex items-center justify-center">
          <button
            type="button"
            onClick={() => setSelectedOrderId(row.id)}
            className="h-8 min-w-[84px] inline-flex items-center justify-center gap-1.5 px-2.5 text-xs font-semibold rounded-full bg-[#CCFBF1]/70 text-[#10746F] border border-[#10746F]/30 hover:bg-[#10746F] hover:text-white transition-colors cursor-pointer whitespace-nowrap"
          >
            <Eye className="w-3.5 h-3.5 shrink-0" />
            <span>Details</span>
          </button>
          {['Delivered', 'Completed'].includes(String(row.orderStatus || row.status || '')) && (
            <button
              type="button"
              onClick={() => setReviewOrderItem(row)}
              className="h-8 inline-flex items-center justify-center gap-1 px-2.5 text-xs font-semibold rounded-full bg-[#103D24] text-white hover:bg-[#00552D] transition-colors cursor-pointer whitespace-nowrap"
            >
              <Star className="w-3 h-3 shrink-0 fill-[#FFAD00] text-[#FFAD00]" />
              <span>Rate</span>
            </button>
          )}
        </div>
      ),
    },
  ];

  const hasActiveFilters = Boolean(
    searchQuery.trim() || activeTab !== 'All Orders' || categoryFilter !== 'All' || datePreset !== 'all'
  );

  return (
    <div className="space-y-3 bg-[#F8FAF9] -mx-4 -my-4 sm:-mx-6 sm:-my-5 px-4 py-4 sm:px-6 sm:py-5 min-h-[calc(100vh-5rem)]">
      <CustomerPageHeader
        title="My Orders"
        showBreadcrumb={false}
        icon={Truck}
        badge={
          <span className="px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#CCFBF1] text-[#10746F] border border-[#14B8A6]/30 tabular-nums">
            {orders.length} Total Orders
          </span>
        }
        actions={
          <button
            type="button"
            onClick={handleDownloadAllInvoices}
            disabled={isDownloadingBulk || eligibleOrders.length === 0}
            className="h-10 inline-flex items-center gap-2 px-4 text-xs sm:text-sm font-semibold rounded-xl bg-[#10746F] text-white hover:bg-[#0D605C] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer whitespace-nowrap shadow-xs"
          >
            {isDownloadingBulk ? (
              <Loader2 className="w-4 h-4 animate-spin shrink-0" />
            ) : (
              <Download className="w-4 h-4 shrink-0" />
            )}
            <span>{isDownloadingBulk ? 'Downloading...' : 'Download All Invoices'}</span>
          </button>
        }
      />

      {/* View Switcher: Orders vs Centralized All-Portal Transactions */}
      <div className="flex flex-wrap items-center gap-2 -mt-1">
        <button
          type="button"
          onClick={() => setViewMode('orders')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'orders'
              ? 'bg-[#10746F] text-white shadow-xs'
              : 'bg-white text-[#64748B] border border-[#E2E8F0] hover:bg-[#CCFBF1]/40 hover:text-[#10746F]'
          }`}
        >
          My Orders List
        </button>
        <button
          type="button"
          onClick={() => setViewMode('centralized')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'centralized'
              ? 'bg-[#10746F] text-white shadow-xs'
              : 'bg-white text-[#64748B] border border-[#E2E8F0] hover:bg-[#CCFBF1]/40 hover:text-[#10746F]'
          }`}
        >
          Centralized Sync View (In &amp; Out)
        </button>
      </div>

      {viewMode === 'centralized' ? (
        <CentralizedTransactionsPanel portal="Customer" interactiveSummaryCards />
      ) : (
        <>
          {ordersError && (
            <div className="p-3.5 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-xs text-[#DC2626] flex flex-col sm:flex-row sm:items-center justify-between gap-2">
              <span className="inline-flex items-center gap-2 font-semibold">
                <AlertCircle className="w-4 h-4 shrink-0" />
                {ordersError}
              </span>
              <button
                type="button"
                onClick={() => loadOrders({ force: true })}
                className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg bg-white border border-[#DC2626]/30 font-bold hover:bg-red-50 cursor-pointer"
              >
                <RefreshCw className="w-3.5 h-3.5" />
                Retry
              </button>
            </div>
          )}

          {/* Quick Order Summary Cards */}
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
            <CustomerStatCard
              title="All Orders"
              value={tabCounts['All Orders'] || 0}
              description="All orders placed"
              icon={Package}
              onClick={() => handleOrderSummaryClick('All Orders')}
            />
            <CustomerStatCard
              title="Processing"
              value={tabCounts.Processing || 0}
              description="Orders being processed"
              icon={Clock}
              onClick={() => handleOrderSummaryClick('Processing')}
            />
            <CustomerStatCard
              title="Completed Orders"
              value={tabCounts.Completed || 0}
              description="Delivered & finalized"
              icon={CheckCircle2}
              onClick={() => handleOrderSummaryClick('Completed')}
            />
            <CustomerStatCard
              title="Cancelled Orders"
              value={tabCounts.Cancelled || 0}
              description="Cancelled orders"
              icon={XCircle}
              onClick={() => handleOrderSummaryClick('Cancelled')}
            />
          </div>

          {/* Compact Order Status Tabs */}
          <div className="bg-white border border-[#E2E8F0] rounded-xl p-1.5 flex flex-nowrap justify-start items-center gap-1 overflow-x-auto shadow-2xs">
            {CUSTOMER_ORDER_STATUSES.map((tab) => {
              const active = activeTab === tab;
              return (
                <button
                  key={tab}
                  type="button"
                  onClick={() => {
                    setActiveTab(tab);
                    pagination.goToPage(1);
                  }}
                  className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold whitespace-nowrap shrink-0 transition-colors cursor-pointer ${
                    active
                      ? 'bg-[#10746F] text-white shadow-xs'
                      : 'text-[#64748B] hover:bg-[#CCFBF1]/70 hover:text-[#10746F]'
                  }`}
                >
                  <span>{tab}</span>
                  <span
                    className={`px-1.5 py-0.5 rounded-full text-[11px] font-bold leading-none tabular-nums ${
                      active ? 'bg-white/20 text-white' : 'bg-[#F1F5F9] text-[#111827]'
                    }`}
                  >
                    {tabCounts[tab] || 0}
                  </span>
                </button>
              );
            })}
          </div>

          {/* Single-Row Search & Filter Toolbar */}
          <div className="bg-white border border-[#E2E8F0] rounded-xl p-2.5 flex flex-wrap lg:flex-nowrap items-center justify-between gap-2.5 shadow-2xs">
            <div className="flex flex-wrap sm:flex-nowrap items-center gap-2.5 flex-1 min-w-0">
              <div className="w-full sm:flex-1 sm:max-w-md min-w-[200px]">
                <CustomerSearch
                  value={searchQuery}
                  onChange={(val) => {
                    setSearchQuery(val);
                    pagination.goToPage(1);
                  }}
                  placeholder="Search orders or products..."
                  className="[&_input]:h-[42px] [&_input]:py-0 [&_input]:rounded-lg [&_input]:border-[#E2E8F0] [&_input]:text-[#111827] [&_input]:placeholder:text-[#64748B]"
                />
              </div>
              {filterConfig.map((f) => (
                <div key={f.key} className="relative shrink-0 min-w-[140px]">
                  <select
                    aria-label={f.label}
                    value={f.value}
                    onChange={(e) => f.onChange(e.target.value)}
                    className="w-full h-[42px] appearance-none pl-3 pr-10 text-xs sm:text-sm font-medium bg-white border border-[#E2E8F0] rounded-lg text-[#111827] focus:outline-none focus:ring-2 focus:ring-[#10746F]/25 focus:border-[#10746F] cursor-pointer"
                  >
                    {f.options.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                  <ChevronDown
                    className="w-4 h-4 text-[#64748B] pointer-events-none absolute right-3.5 top-1/2 -translate-y-1/2"
                    aria-hidden="true"
                  />
                </div>
              ))}
              {hasActiveFilters && (
                <button
                  type="button"
                  onClick={handleResetFilters}
                  className="h-[42px] px-3.5 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-[#F8FAF9] text-[#64748B] hover:text-[#111827] hover:bg-[#F1F5F9] cursor-pointer whitespace-nowrap transition-colors"
                >
                  Reset
                </button>
              )}
            </div>
            <div className="text-xs font-medium text-[#64748B] whitespace-nowrap shrink-0 px-2">
              <strong className="text-[#111827] font-bold tabular-nums">{filteredOrders.length}</strong>{' '}
              {filteredOrders.length === 1 ? 'order' : 'orders'}
            </div>
          </div>

          {/* Orders Table */}
          <CustomerOrderTable
            columns={columns}
            data={pagination.paginatedData}
            rowKey="id"
            tableClassName="table-fixed min-w-[1180px] [&_thead_tr]:bg-[#CCFBF1] [&_thead_tr]:border-b [&_thead_tr]:border-[#14B8A6]/25 [&_th]:px-3 [&_th]:py-3 [&_th]:text-[11px] [&_th]:font-bold [&_th]:text-[#10746F] [&_th]:tracking-wider [&_tbody_tr]:bg-white [&_tbody_tr]:min-h-[64px] [&_tbody_tr:hover]:bg-[#F8FAF9] [&_td]:px-3 [&_td]:py-2.5 [&_td]:align-middle [&_td]:border-b [&_td]:border-[#E2E8F0] [&_tbody_tr:last-child_td]:border-b-0"
            enablePagination={false}
            emptyTitle={`No ${activeTab === 'All Orders' ? '' : activeTab} Orders Found`}
            emptyDescription="Select a different status tab or clear your active filters."
            emptyIcon={Truck}
            onResetFilters={handleResetFilters}
            footer={
              <CustomerPagination
                {...pagination}
                entityLabel="orders"
                pageSizeOptions={[5, 8, 15, 25]}
              />
            }
          />
        </>
      )}

      <CustomerOrderDetailsModal
        order={selectedOrder}
        isOpen={Boolean(selectedOrder)}
        onClose={() => setSelectedOrderId(null)}
        onViewInvoice={handleViewInvoice}
        onDownloadInvoice={handleDownloadInvoice}
        isDownloadingInvoice={downloadingInvoiceId === selectedOrder?.id}
        onPaymentUpdated={handleOrderPaymentUpdated}
      />
      <CustomerInvoicePreviewModal
        isOpen={Boolean(invoicePreviewOrder)}
        order={invoicePreviewOrder}
        customerProfile={profile}
        onClose={() => setInvoicePreviewOrder(null)}
        onDownloadPdf={handleDownloadInvoice}
        isDownloading={Boolean(invoicePreviewOrder && downloadingInvoiceId === invoicePreviewOrder.id)}
      />
      {downloadingPdfOrder && (
        <CustomerInvoicePreviewModal
          isOpen={true}
          order={downloadingPdfOrder}
          customerProfile={profile}
          offscreen={true}
        />
      )}
      <RateReviewDrawer
        open={Boolean(reviewOrderItem)}
        orderItem={reviewOrderItem}
        onClose={() => setReviewOrderItem(null)}
      />
    </div>
  );
}

export default MyOrders;
