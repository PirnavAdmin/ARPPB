import { useState, useMemo, useEffect, useRef } from 'react';
import dayjs from 'dayjs';
import {
  Truck,
  Clock,
  CheckCircle2,
  XCircle,
  Package,
  Eye,
  AlertCircle,
  RefreshCw,
  Loader2,
  Download,
  FileText,
} from 'lucide-react';
import api from '../../../API/Config';
import { useCustomer } from '../context/useCustomer';
import { CUSTOMER_ORDER_STATUSES } from '../data/customerData';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerFilters from '../components/CustomerFilters';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CompactOrderId from '../components/CompactOrderId';
import CustomerPagination from '../components/CustomerPagination';
import CustomerStatusBadge from '../components/CustomerStatusBadge';
import CustomerOrderDetailsModal from '../components/CustomerOrderDetailsModal';
import CustomerInvoicePreviewModal, { exportInvoiceElementToPdf } from '../components/CustomerInvoicePreviewModal';
import { fetchCustomerOrderById } from '../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../data/customerDtoAdapter';

export function MyOrders() {
  const { orders, categories, ordersLoading, ordersError, loadOrders, profile } = useCustomer();

  const [activeTab, setActiveTab] = useState('All Orders');
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);
  const [categoryFilter, setCategoryFilter] = useState('All');
  const [datePreset, setDatePreset] = useState('all');

  const [selectedOrderId, setSelectedOrderId] = useState(null);
  const [downloadingInvoiceId, setDownloadingInvoiceId] = useState(null);
  const [isDownloadingBulk, setIsDownloadingBulk] = useState(false);
  const [invoicePreviewOrder, setInvoicePreviewOrder] = useState(null);
  const [downloadingPdfOrder, setDownloadingPdfOrder] = useState(null);

  const handleDownloadInvoice = async (row) => {
    const orderCode = row?.orderId || row?.id;
    if (!orderCode || downloadingInvoiceId) return;
    setDownloadingInvoiceId(row.id);
    try {
      const isModalOpenForRow = invoicePreviewOrder?.id === row.id;
      if (!isModalOpenForRow) {
        setDownloadingPdfOrder(row);
        await new Promise((resolve) => setTimeout(resolve, 200));
      }
      const el = document.getElementById('arppb-invoice-body');
      await exportInvoiceElementToPdf(el, `ARPPB_Invoice_${orderCode}.pdf`);
    } catch (err) {
      console.error('Failed to download invoice:', err);
    } finally {
      setDownloadingPdfOrder(null);
      setDownloadingInvoiceId(null);
    }
  };

  const handleDownloadAllInvoices = async () => {
    if (isDownloadingBulk) return;
    if (eligibleOrders.length === 0) {
      return;
    }
    setIsDownloadingBulk(true);
    try {
      const orderIds = eligibleOrders.map((o) => o.orderId || o.id).join(',');
      const response = await api.get('/api/v1/customer/orders/invoices/bulk', {
        params: { orderIds },
        responseType: 'blob',
      });
      const blob = new Blob([response.data], { type: 'application/zip' });
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = `AgriConnect_Invoices_${new Date().toISOString().slice(0, 10).replace(/-/g, '')}.zip`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.URL.revokeObjectURL(url);
    } catch (err) {
      console.error('Failed to download invoices:', err);
    } finally {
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
  }, [orders, activeTab, categoryFilter, datePreset, debouncedSearch]);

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
  ];

  const columns = [
    {
      key: 'id',
      label: 'Order ID',
      align: 'left',
      widthClass: 'w-[15%]',
      sortable: true,
      render: (row) => (
        <div className="min-w-0 leading-tight">
          <CompactOrderId value={row.id} className="font-bold text-[#0F766E]" />
          {row.transactionId && (
            <CompactOrderId
              value={row.transactionId}
              className="text-[11px] font-mono text-[#64748B] mt-0.5"
              showCopy={false}
            />
          )}
        </div>
      ),
    },
    {
      key: 'orderDate',
      label: 'Order Date',
      align: 'center',
      widthClass: 'w-[10%]',
      sortable: true,
      render: (row) => <span className="text-xs whitespace-nowrap">{formatDate(row.orderDate)}</span>,
    },
    {
      key: 'product',
      label: 'Product & Seller',
      widthClass: 'w-[18%]',
      sortable: true,
      render: (row) => {
        const sellerType =
          row.sellerType && row.sellerType !== 'Vendor'
            ? row.sellerType
            : String(row.id || '').startsWith('FS-')
            ? 'Farmer'
            : 'Vendor';
        return (
          <div className="leading-tight">
            <span className="font-semibold text-[#0F172A] block truncate" title={row.product}>{row.product}</span>
            <div className="flex flex-wrap items-center gap-1 text-[11px] text-[#64748B] mt-0.5">
              <span className="truncate max-w-[120px]" title={row.sellerName || 'Verified Seller'}>{row.sellerName || 'Verified Seller'}</span>
              <span
                className={`px-1.5 py-0 rounded-full text-[10px] font-bold leading-4 ${
                  sellerType === 'Farmer'
                    ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                    : 'bg-[#CCFBF1] text-[#0F766E]'
                }`}
              >
                {sellerType}
              </span>
            </div>
          </div>
        );
      },
    },
    {
      key: 'quantity',
      label: 'Quantity',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="font-semibold whitespace-nowrap">
          {row.quantity} {row.unit}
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
        <span className="font-bold text-[#0F766E] whitespace-nowrap">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'orderStatus',
      label: 'Order & OTP Status',
      align: 'center',
      widthClass: 'w-[12%]',
      render: (row) => (
        <div className="flex flex-col items-center gap-1">
          <CustomerStatusBadge status={row.orderStatus} size="xs" />
          {row.otpStatus && (
            <span className="text-[10px] font-semibold text-[#64748B]">
              OTP: <strong className="text-[#0F766E]">{row.otpStatus}</strong>
            </span>
          )}
        </div>
      ),
    },
    {
      key: 'expectedDeliveryDate',
      label: 'Expected Delivery Date',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-xs whitespace-nowrap">{formatDate(row.expectedDeliveryDate)}</span>
      ),
    },
    {
      key: 'expectedPaymentDate',
      label: 'Expected Payment Date',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-xs whitespace-nowrap">{formatDate(row.expectedPaymentDate)}</span>
      ),
    },
    {
      key: 'actions',
      label: 'Action',
      align: 'center',
      widthClass: 'w-[8%]',
      render: (row) => {
        const isEligible = !['Cancelled', 'Rejected'].includes(row.orderStatus);
        const isDownloading = downloadingInvoiceId === row.id;
        return (
          <div className="flex flex-col items-center gap-1">
            <button
              type="button"
              onClick={() => setSelectedOrderId(row.id)}
              className="w-full max-w-[120px] h-7 inline-flex items-center justify-center gap-1 px-2 text-[11px] font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
            >
              <Eye className="w-3 h-3" />
              <span>Details</span>
            </button>
            {isEligible && (
              <>
                <button
                  type="button"
                  onClick={() => setInvoicePreviewOrder(row)}
                  className="w-full max-w-[120px] h-7 inline-flex items-center justify-center gap-1 px-2 text-[11px] font-semibold rounded-lg bg-[#ECFDF5] text-[#14532D] border border-[#14532D]/25 hover:bg-[#14532D] hover:text-white transition-colors cursor-pointer whitespace-nowrap"
                >
                  <FileText className="w-3 h-3" />
                  <span>View Invoice</span>
                </button>
                <button
                  type="button"
                  onClick={() => handleDownloadInvoice(row)}
                  disabled={isDownloading}
                  className="w-full max-w-[120px] h-7 inline-flex items-center justify-center gap-1 px-2 text-[11px] font-semibold rounded-lg bg-white text-[#0F766E] border border-[#0F766E]/30 hover:bg-[#CCFBF1]/50 disabled:opacity-60 transition-colors cursor-pointer whitespace-nowrap"
                >
                  {isDownloading ? (
                    <Loader2 className="w-3 h-3 animate-spin" />
                  ) : (
                    <Download className="w-3 h-3" />
                  )}
                  <span>{isDownloading ? 'Saving...' : 'Download Invoice'}</span>
                </button>
              </>
            )}
          </div>
        );
      },
    },
  ];

  const activeFulfilmentCount = orders.filter(
    (o) => !['New', 'Completed', 'Cancelled'].includes(o.orderStatus)
  ).length;

  return (
    <div className="space-y-2.5 sm:space-y-3">
      <CustomerPageHeader
        title="My Orders"
        showBreadcrumb={false}
        icon={Truck}
        badge={`${orders.length} Total Orders`}
      />

      {ordersError && (
        <div className="p-4 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-xs text-[#DC2626] flex flex-col sm:flex-row sm:items-center justify-between gap-2">
          <span className="inline-flex items-center gap-2 font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0" />
            {ordersError}
          </span>
          <button
            type="button"
            onClick={() => loadOrders({ force: true })}
            className="inline-flex items-center gap-1 px-3 py-1 rounded-lg bg-white border border-[#DC2626]/30 font-bold hover:bg-red-50 cursor-pointer"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            Retry
          </button>
        </div>
      )}

      {ordersLoading && (
        <div className="p-4 rounded-xl bg-white border border-[#E2E8F0] text-xs text-[#64748B] flex items-center gap-2">
          <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
          <span>Refreshing orders...</span>
        </div>
      )}

      {/* Quick Order Summary Cards */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-2.5 sm:gap-3">
        <CustomerStatCard
          title="New / Awaiting OTP"
          value={tabCounts.New || 0}
          icon={Clock}
        />
        <CustomerStatCard
          title="Active Fulfilment"
          value={activeFulfilmentCount}
          icon={Package}
        />
        <CustomerStatCard
          title="Completed Orders"
          value={tabCounts.Completed || 0}
          icon={CheckCircle2}
        />
        <CustomerStatCard
          title="Cancelled Orders"
          value={tabCounts.Cancelled || 0}
          icon={XCircle}
        />
      </div>

      {/* 9 Order Status Tabs */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-1 flex flex-nowrap justify-start items-center gap-1 overflow-x-auto shadow-xs">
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
              className={`inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] font-bold whitespace-nowrap shrink-0 transition-colors cursor-pointer ${
                active
                  ? 'bg-[#0F766E] text-white shadow-xs'
                  : 'text-[#64748B] hover:bg-[#CCFBF1]/50 hover:text-[#0F766E]'
              }`}
            >
              <span>{tab}</span>
              <span
                className={`px-1.5 py-0.5 rounded-full text-[10px] leading-none ${
                  active ? 'bg-white/20 text-white' : 'bg-[#F8FAFC] text-[#0F172A]'
                }`}
              >
                {tabCounts[tab] || 0}
              </span>
            </button>
          );
        })}
      </div>

      {/* Compact Single-Row Search & Filter Toolbar */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-2.5 flex flex-wrap lg:flex-nowrap items-center justify-between gap-2 shadow-xs">
        <div className="flex flex-wrap sm:flex-nowrap items-center gap-2 flex-1 min-w-0">
          <div className="w-full sm:w-64 lg:w-72">
            <CustomerSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search orders..."
              className="[&_input]:h-9 [&_input]:py-0"
            />
          </div>
          {filterConfig.map((f) => (
            <select
              key={f.key}
              aria-label={f.label}
              value={f.value}
              onChange={(e) => f.onChange(e.target.value)}
              className="h-9 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
            >
              {f.options.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          ))}
          <button
            type="button"
            onClick={handleDownloadAllInvoices}
            disabled={isDownloadingBulk || eligibleOrders.length === 0}
            className="h-9 inline-flex items-center gap-1.5 px-3 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer whitespace-nowrap shadow-xs"
          >
            {isDownloadingBulk ? (
              <Loader2 className="w-3.5 h-3.5 animate-spin" />
            ) : (
              <Download className="w-3.5 h-3.5" />
            )}
            <span>{isDownloadingBulk ? 'Downloading...' : 'Download All Invoices'}</span>
          </button>
          {(searchQuery.trim() || activeTab !== 'All Orders' || categoryFilter !== 'All' || datePreset !== 'all') && (
            <button
              type="button"
              onClick={handleResetFilters}
              className="h-9 px-2.5 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#64748B] hover:text-[#0F172A] cursor-pointer whitespace-nowrap"
            >
              Reset
            </button>
          )}
        </div>
        <div className="text-xs font-semibold text-[#64748B] whitespace-nowrap shrink-0">
          <strong className="text-[#0F172A]">{filteredOrders.length}</strong> Orders
        </div>
      </div>

      {/* Orders Table */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl overflow-hidden shadow-xs">
        <CustomerOrderTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
          tableClassName="table-fixed min-w-[1160px]"
          enablePagination={false}
          emptyTitle={`No ${activeTab === 'All Orders' ? '' : activeTab} Orders Found`}
          emptyDescription="Select a different status tab or clear your active filters."
          emptyIcon={Truck}
          onResetFilters={handleResetFilters}
        />
        <CustomerPagination {...pagination} pageSizeOptions={[5, 8, 15, 25]} />
      </div>

      <CustomerOrderDetailsModal
        order={selectedOrder}
        isOpen={Boolean(selectedOrder)}
        onClose={() => setSelectedOrderId(null)}
        onDownloadInvoice={handleDownloadInvoice}
        isDownloadingInvoice={downloadingInvoiceId === selectedOrder?.id}
      />
      <CustomerInvoicePreviewModal
        isOpen={Boolean(invoicePreviewOrder)}
        order={invoicePreviewOrder}
        customerProfile={profile}
        onClose={() => setInvoicePreviewOrder(null)}
        onDownloadPdf={handleDownloadInvoice}
        isDownloading={Boolean(invoicePreviewOrder && downloadingInvoiceId === invoicePreviewOrder.id)}
      />
      {downloadingPdfOrder && !invoicePreviewOrder && (
        <CustomerInvoicePreviewModal
          isOpen={true}
          order={downloadingPdfOrder}
          customerProfile={profile}
          offscreen={true}
        />
      )}
    </div>
  );
}

export default MyOrders;
