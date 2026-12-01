import React, { useState, useMemo, useEffect } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { ShoppingCart, Building2, Store, Plus, X } from 'lucide-react';
import { useMiddleman } from '../../../context/middleman';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { PurchaseHistoryTable } from '../components/history/PurchaseHistoryTable';
import { VendorSalesTable } from '../components/history/VendorSalesTable';
import { CustomerSalesTable } from '../components/history/CustomerSalesTable';
import { SearchInput } from '../components/common/SearchInput';
import { FilterDropdown } from '../components/common/FilterDropdown';
import { Pagination } from '../components/common/Pagination';
import { SectionCard } from '../components/common/SectionCard';
import { StatusBadge } from '../components/common/StatusBadge';
import { CROP_LIST } from '../../../utils/middleman/transactionHelpers';
import { formatINR, formatDate, formatQuantity } from '../../../utils/middleman/formatters';
import { fetchMiddlemanTransactionHistoryApi } from '../../../services/middleman';
import { fetchMiddlemanPurchaseByIdApi } from '../../../services/middlemanPurchaseService';
import { fetchMiddlemanVendorSaleByIdApi } from '../../../services/middlemanVendorService';
import { fetchMiddlemanCustomerSaleByIdApi } from '../../../services/middlemanCustomerService';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../utils/middleman/paymentStatusHelpers';

export const SalesHistoryPage = () => {
  const location = useLocation();
  const navigate = useNavigate();
  const {
    purchases,
    vendorSales,
    customerSales,
    refreshPurchases,
    refreshVendorSales,
    refreshCustomerSales,
  } = useMiddleman();

  // Active tab: 'farmer' (1st), 'vendor' (2nd), or 'customer' (3rd)
  const [activeTab, setActiveTab] = useState(() => {
    if (location.state?.activeTab === 'vendor') return 'vendor';
    if (location.state?.activeTab === 'customer') return 'customer';
    return 'farmer';
  });

  const [searchTerm, setSearchTerm] = useState(location.state?.partyFilter || '');
  const [cropFilter, setCropFilter] = useState('ALL');
  const [otpFilter, setOtpFilter] = useState('ALL');
  const [currentPage, setCurrentPage] = useState(1);
  const pageSize = 8;

  const [selectedPurchase, setSelectedPurchase] = useState(null);
  const [selectedSale, setSelectedSale] = useState(null);

  useEffect(() => {
    fetchMiddlemanTransactionHistoryApi({ tab: activeTab, page: 1, pageSize: 100 }).catch(() => null);
    if (activeTab === 'farmer') refreshPurchases?.();
    else if (activeTab === 'vendor') refreshVendorSales?.();
    else refreshCustomerSales?.();
  }, [activeTab, refreshPurchases, refreshVendorSales, refreshCustomerSales]);

  const handleViewPurchaseDetails = async (p) => {
    setSelectedPurchase(p);
    const id = p?.purchaseId || p?.id;
    if (id) {
      const detail = await fetchMiddlemanPurchaseByIdApi(id);
      if (detail) {
        setSelectedPurchase((prev) => (prev ? { ...prev, ...detail } : prev));
      }
    }
  };

  const handleViewVendorSaleDetails = async (s) => {
    setSelectedSale({ ...s, isCustomer: false });
    const id = s?.saleId || s?.id;
    if (id) {
      const detail = await fetchMiddlemanVendorSaleByIdApi(id);
      if (detail) {
        setSelectedSale((prev) => (prev ? { ...prev, ...detail, isCustomer: false } : prev));
      }
    }
  };

  const handleViewCustomerSaleDetails = async (s) => {
    setSelectedSale({ ...s, isCustomer: true });
    const id = s?.saleId || s?.id;
    if (id) {
      const detail = await fetchMiddlemanCustomerSaleByIdApi(id);
      if (detail) {
        setSelectedSale((prev) => (prev ? { ...prev, ...detail, isCustomer: true } : prev));
      }
    }
  };

  useEffect(() => {
    if (location.state?.activeTab) {
      setActiveTab(location.state.activeTab);
    }
    if (location.state?.partyFilter) {
      setSearchTerm(location.state.partyFilter);
    }
  }, [location.state]);

  // 1. Filter Farmer Purchases
  const filteredPurchases = useMemo(() => {
    return purchases.filter((p) => {
      const matchSearch =
        !searchTerm ||
        (p.purchaseId && p.purchaseId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.farmerName && p.farmerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (p.cropName && p.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || p.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || p.otpStatus === otpFilter;

      return matchSearch && matchCrop && matchOtp;
    });
  }, [purchases, searchTerm, cropFilter, otpFilter]);

  // 2. Filter Vendor Sales
  const filteredVendorSales = useMemo(() => {
    return vendorSales.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.businessName && s.businessName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.vendorName && s.vendorName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.cropName && s.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || s.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || s.otpStatus === otpFilter;

      return matchSearch && matchCrop && matchOtp;
    });
  }, [vendorSales, searchTerm, cropFilter, otpFilter]);

  // 3. Filter Customer Sales
  const filteredCustomerSales = useMemo(() => {
    return customerSales.filter((s) => {
      const matchSearch =
        !searchTerm ||
        (s.saleId && s.saleId.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.customerName && s.customerName.toLowerCase().includes(searchTerm.toLowerCase())) ||
        (s.cropName && s.cropName.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchCrop = cropFilter === 'ALL' || s.cropName === cropFilter;
      const matchOtp = otpFilter === 'ALL' || s.otpStatus === otpFilter;

      return matchSearch && matchCrop && matchOtp;
    });
  }, [customerSales, searchTerm, cropFilter, otpFilter]);

  const currentDataset =
    activeTab === 'farmer'
      ? filteredPurchases
      : activeTab === 'vendor'
        ? filteredVendorSales
        : filteredCustomerSales;
  const totalItems = currentDataset.length;
  const paginatedData = currentDataset.slice((currentPage - 1) * pageSize, currentPage * pageSize);

  return (
    <div className="space-y-6">
      <MiddlemanPageHeader
        title="Sales Order History"
        subtitle="Auditable records of farmer produce procurement, commercial vendor sales, and retail consumer sales."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              onClick={() => navigate('/middleman/purchases')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold bg-brand-primary text-white hover:bg-brand-primary-dark shadow-xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5" />
              <span>New Purchase</span>
            </button>
            <button
              type="button"
              onClick={() => navigate('/middleman/sales/vendors')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold border border-brand-border bg-white hover:bg-slate-50 text-[#1F2937] shadow-2xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5 text-brand-primary" />
              <span>Vendor Sale</span>
            </button>
            <button
              type="button"
              onClick={() => navigate('/middleman/sales/customers')}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold border border-brand-border bg-white hover:bg-slate-50 text-[#1F2937] shadow-2xs cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5 text-brand-primary" />
              <span>Customer Sale</span>
            </button>
          </div>
        }
      />

      {/* Primary Section Selector: 1. Farmer Purchase History, 2. Sales to Vendors, 3. Sales to Customers */}
      <div className="flex flex-wrap items-center border-b border-brand-border gap-3">
        <button
          type="button"
          onClick={() => {
            setActiveTab('farmer');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${activeTab === 'farmer'
              ? 'border-brand-primary text-brand-primary'
              : 'border-transparent text-brand-muted hover:text-[#1F2937]'
            }`}
        >
          <ShoppingCart className="w-4 h-4" />
          <span>Farmer Purchase History</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-brand-muted">
            {purchases.length}
          </span>
        </button>

        <button
          type="button"
          onClick={() => {
            setActiveTab('vendor');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${activeTab === 'vendor'
              ? 'border-brand-primary text-brand-primary'
              : 'border-transparent text-brand-muted hover:text-[#1F2937]'
            }`}
        >
          <Building2 className="w-4 h-4" />
          <span>Sales to Vendors</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-brand-muted">
            {vendorSales.length}
          </span>
        </button>

        <button
          type="button"
          onClick={() => {
            setActiveTab('customer');
            setCurrentPage(1);
          }}
          className={`flex items-center gap-2 pb-3 px-3 text-sm font-bold border-b-2 transition-all cursor-pointer ${activeTab === 'customer'
              ? 'border-brand-primary text-brand-primary'
              : 'border-transparent text-brand-muted hover:text-[#1F2937]'
            }`}
        >
          <Store className="w-4 h-4" />
          <span>Sales to Customers</span>
          <span className="px-2 py-0.5 text-xs rounded-full bg-slate-100 text-brand-muted">
            {customerSales.length}
          </span>
        </button>
      </div>

      {/* Search & Filter Bar */}
      <div className="flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3 bg-white p-4 rounded-2xl border border-brand-border">
        <SearchInput
          value={searchTerm}
          onChange={(val) => {
            setSearchTerm(val);
            setCurrentPage(1);
          }}
          placeholder={
            activeTab === 'farmer'
              ? 'Search by Purchase ID, Farmer Name, Crop...'
              : activeTab === 'vendor'
                ? 'Search by Vendor, Order ID, Crop...'
                : 'Search by Customer, Order ID, Crop...'
          }
          className="w-full sm:max-w-xs"
        />

        <div className="flex flex-wrap items-center gap-2.5">
          <FilterDropdown
            label="Crop"
            value={cropFilter}
            onChange={(val) => {
              setCropFilter(val);
              setCurrentPage(1);
            }}
            options={CROP_LIST}
          />

          <FilterDropdown
            label="OTP Status"
            value={otpFilter}
            onChange={(val) => {
              setOtpFilter(val);
              setCurrentPage(1);
            }}
            options={['Confirmed', 'Pending', 'Draft', 'Rejected', 'Expired']}
          />
        </div>
      </div>

      {/* Selected Section Table */}
      <SectionCard bodyClassName="p-0">
        {activeTab === 'farmer' ? (
          <PurchaseHistoryTable
            purchases={paginatedData}
            onViewDetails={handleViewPurchaseDetails}
          />
        ) : activeTab === 'vendor' ? (
          <VendorSalesTable
            sales={paginatedData}
            onViewDetails={handleViewVendorSaleDetails}
          />
        ) : (
          <CustomerSalesTable
            sales={paginatedData}
            onViewDetails={handleViewCustomerSaleDetails}
          />
        )}

        <Pagination
          currentPage={currentPage}
          totalItems={totalItems}
          pageSize={pageSize}
          onPageChange={setCurrentPage}
        />
      </SectionCard>

      {/* Complete Purchase Detail Modal */}
      {selectedPurchase && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-xl bg-white rounded-2xl shadow-2xl border border-brand-border p-6 space-y-4 max-h-[90vh] overflow-y-auto">
            {(() => {
              const total = Number(selectedPurchase.totalAmount) || 0;
              const paid = Number(selectedPurchase.paidAmount) || 0;
              const due = selectedPurchase.outstandingAmount !== undefined && selectedPurchase.outstandingAmount !== null
                ? Number(selectedPurchase.outstandingAmount)
                : Math.max(0, total - paid);
              const payStatus = selectedPurchase.paymentStatus || calculatePaymentStatus(total, paid, due);
              const history = selectedPurchase.paymentHistory || [];

              return (
                <>
                  <div className="flex items-center justify-between pb-3 border-b border-brand-border">
                    <div>
                      <div className="flex items-center gap-2">
                        <h3 className="text-base sm:text-lg font-bold text-[#1F2937]">
                          Purchase Record &bull; <span className="font-mono text-brand-primary">{selectedPurchase.purchaseId}</span>
                        </h3>
                        <StatusBadge status={selectedPurchase.otpStatus} size="sm" />
                        <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                          {payStatus}
                        </span>
                      </div>
                      <p className="text-xs text-brand-muted">Procured on {formatDate(selectedPurchase.purchaseDate)}</p>
                    </div>

                    <button
                      type="button"
                      onClick={() => setSelectedPurchase(null)}
                      className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

                  {/* 3-Card Financial Overview */}
                  <div className="grid grid-cols-3 gap-2.5">
                    <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
                      <span className="text-[11px] text-brand-muted block">Total Amount</span>
                      <span className="text-base font-black text-brand-primary">{formatINR(total)}</span>
                    </div>
                    <div className="p-3 bg-emerald-50/50 rounded-xl border border-emerald-100">
                      <span className="text-[11px] text-emerald-700 block">Paid Settled</span>
                      <span className="text-base font-black text-emerald-700">{formatINR(paid)}</span>
                    </div>
                    <div className="p-3 bg-amber-50/50 rounded-xl border border-amber-100">
                      <span className="text-[11px] text-amber-700 block">Due Balance</span>
                      <span className="text-base font-black text-amber-700">{formatINR(due)}</span>
                    </div>
                  </div>

                  {/* Payment History Installments Table */}
                  {history.length > 0 && (
                    <div className="space-y-1.5 pt-1">
                      <span className="font-bold text-xs text-[#1F2937] block">
                        Payment Installments History ({history.length}):
                      </span>
                      <div className="max-h-32 overflow-y-auto rounded-xl border border-brand-border bg-slate-50/50">
                        <table className="w-full text-left text-xs">
                          <thead className="bg-slate-100 text-brand-muted border-b border-brand-border text-[11px]">
                            <tr>
                              <th className="px-2.5 py-1">Receipt ID</th>
                              <th className="px-2.5 py-1">Date</th>
                              <th className="px-2.5 py-1">Mode</th>
                              <th className="px-2.5 py-1 text-right">Amount Paid</th>
                              <th className="px-2.5 py-1 text-right">Balance After</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-brand-border">
                            {history.map((h, idx) => (
                              <tr key={h.id || idx}>
                                <td className="px-2.5 py-1 font-mono text-brand-primary font-bold">{h.paymentCode || `PAY-${idx + 1}`}</td>
                                <td className="px-2.5 py-1 whitespace-nowrap">{String(h.paymentDate || h.createdAt || '').slice(0, 10)}</td>
                                <td className="px-2.5 py-1">{h.paymentMode || 'NEFT'}</td>
                                <td className="px-2.5 py-1 text-right font-bold text-emerald-600">{formatINR(h.paymentAmount || h.amount)}</td>
                                <td className="px-2.5 py-1 text-right font-medium text-slate-700">{formatINR(h.balanceAfter)}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </div>
                  )}

                  {/* Details Breakdown */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
                    <div className="p-3 bg-slate-50 rounded-xl space-y-1.5">
                      <span className="font-bold text-brand-muted uppercase tracking-wider block text-[10px]">Farmer Supplier</span>
                      <div className="font-bold text-[#1F2937]">{selectedPurchase.farmerName || 'Farmer'}</div>
                      {selectedPurchase.farmerMobile && (
                        <div className="text-brand-muted">
                          {selectedPurchase.farmerMobile.startsWith('+')
                            ? selectedPurchase.farmerMobile
                            : `+91 ${selectedPurchase.farmerMobile}`}
                        </div>
                      )}
                      {selectedPurchase.farmerLocation && (
                        <div className="text-brand-muted">{selectedPurchase.farmerLocation}</div>
                      )}
                    </div>

                    <div className="p-3 bg-slate-50 rounded-xl space-y-1.5">
                      <span className="font-bold text-brand-muted uppercase tracking-wider block text-[10px]">Produce Specs</span>
                      <div>
                        <span className="text-brand-muted">Crop: </span>
                        <span className="font-bold text-[#1F2937]">
                          {selectedPurchase.variety && selectedPurchase.variety !== 'Standard' && !selectedPurchase.cropName?.includes(selectedPurchase.variety)
                            ? `${selectedPurchase.cropName || 'Produce'} (${selectedPurchase.variety})`
                            : (selectedPurchase.cropName || selectedPurchase.variety || 'Produce')}
                        </span>
                      </div>
                      <div>
                        <span className="text-brand-muted">Quantity: </span>
                        <span className="font-bold text-[#1F2937]">
                          {formatQuantity(selectedPurchase.quantity, selectedPurchase.unit || 'Quintal')}
                        </span>
                      </div>
                      <div>
                        <span className="text-brand-muted">Purchase Rate: </span>
                        <span className="font-bold text-[#1F2937]">
                          {formatINR(selectedPurchase.rate)} / {selectedPurchase.unit || 'Quintal'}
                        </span>
                      </div>
                    </div>
                  </div>

                  {/* Charges */}
                  <div className="p-3 bg-slate-50 rounded-xl space-y-1.5 text-xs">
                    <span className="font-bold text-brand-muted uppercase tracking-wider block text-[10px]">Cost Composition</span>
                    <div className="flex justify-between text-brand-muted">
                      <span>Crop Subtotal:</span>
                      <span className="font-semibold text-[#1F2937]">
                        {formatINR(selectedPurchase.subtotal ?? (Number(selectedPurchase.quantity) * Number(selectedPurchase.rate)))}
                      </span>
                    </div>
                    <div className="flex justify-between text-brand-muted">
                      <span>Transport / Loading / Other Surcharges:</span>
                      <span className="font-semibold text-[#1F2937]">
                        {formatINR(
                          selectedPurchase.additionalCharges ??
                          ((Number(selectedPurchase.transportation) || 0) +
                            (Number(selectedPurchase.loading) || 0) +
                            (Number(selectedPurchase.otherCharges) || 0))
                        )}
                      </span>
                    </div>
                    <div className="flex justify-between text-brand-primary font-medium pt-1 border-t border-slate-200">
                      <span>Calculated Landed Cost per {selectedPurchase.unit || 'Quintal'}:</span>
                      <span className="font-bold">
                        {formatINR(
                          selectedPurchase.averageCostPerUnit ??
                          (Number(selectedPurchase.quantity) > 0
                            ? Number((Number(selectedPurchase.totalAmount) / Number(selectedPurchase.quantity)).toFixed(2))
                            : Number(selectedPurchase.rate) || 0),
                          true
                        )}
                      </span>
                    </div>
                  </div>

                  {/* Notes */}
                  {selectedPurchase.notes && (
                    <div className="p-3 bg-slate-50 rounded-xl text-xs">
                      <span className="font-semibold text-brand-muted block mb-0.5">Notes:</span>
                      <p className="text-[#1F2937]">{selectedPurchase.notes}</p>
                    </div>
                  )}

                  <div className="flex justify-end pt-2 border-t border-brand-border">
                    <button
                      type="button"
                      onClick={() => setSelectedPurchase(null)}
                      className="px-5 py-2 rounded-xl text-xs font-semibold bg-slate-100 hover:bg-slate-200 text-[#1F2937] cursor-pointer"
                    >
                      Close
                    </button>
                  </div>
                </>
              );
            })()}
          </div>
        </div>
      )}

      {/* Sale Record Detail Modal */}
      {selectedSale && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-lg bg-white rounded-2xl shadow-2xl border border-brand-border p-6 space-y-4 max-h-[90vh] overflow-y-auto">
            {(() => {
              const total = Number(selectedSale.totalAmount ?? selectedSale.finalAmount ?? 0);
              const received = Number(selectedSale.paidAmount ?? 0);
              const due = selectedSale.outstandingAmount !== undefined && selectedSale.outstandingAmount !== null
                ? Number(selectedSale.outstandingAmount)
                : Math.max(0, total - received);
              const payStatus = selectedSale.paymentStatus || calculatePaymentStatus(total, received, due);
              const history = selectedSale.paymentHistory || [];

              return (
                <>
                  <div className="flex items-center justify-between pb-3 border-b border-brand-border">
                    <div>
                      <div className="flex items-center gap-2">
                        <h3 className="text-base font-bold text-[#1F2937]">
                          Order #{String(selectedSale.saleId || '').replace(/^#/, '')}
                        </h3>
                        <StatusBadge status={selectedSale.otpStatus} size="sm" />
                        <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                          {payStatus}
                        </span>
                      </div>
                      <p className="text-xs text-brand-muted">Date: {formatDate(selectedSale.salesDate)}</p>
                    </div>

                    <button
                      type="button"
                      onClick={() => setSelectedSale(null)}
                      className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
                    >
                      <X className="w-5 h-5" />
                    </button>
                  </div>

                  {/* 3-Card Financial Overview */}
                  <div className="grid grid-cols-3 gap-2.5">
                    <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
                      <span className="text-[11px] text-brand-muted block">Total Order</span>
                      <span className="text-base font-black text-brand-primary">{formatINR(total)}</span>
                    </div>
                    <div className="p-3 bg-emerald-50/50 rounded-xl border border-emerald-100">
                      <span className="text-[11px] text-emerald-700 block">Received</span>
                      <span className="text-base font-black text-emerald-700">{formatINR(received)}</span>
                    </div>
                    <div className="p-3 bg-amber-50/50 rounded-xl border border-amber-100">
                      <span className="text-[11px] text-amber-700 block">Due Balance</span>
                      <span className="text-base font-black text-amber-700">{formatINR(due)}</span>
                    </div>
                  </div>

                  {/* Payment History Installments Table */}
                  {history.length > 0 && (
                    <div className="space-y-1.5 pt-1">
                      <span className="font-bold text-xs text-[#1F2937] block">
                        Payment Receipts History ({history.length}):
                      </span>
                      <div className="max-h-32 overflow-y-auto rounded-xl border border-brand-border bg-slate-50/50">
                        <table className="w-full text-left text-xs">
                          <thead className="bg-slate-100 text-brand-muted border-b border-brand-border text-[11px]">
                            <tr>
                              <th className="px-2.5 py-1">Receipt ID</th>
                              <th className="px-2.5 py-1">Date</th>
                              <th className="px-2.5 py-1">Mode</th>
                              <th className="px-2.5 py-1 text-right">Amount Received</th>
                              <th className="px-2.5 py-1 text-right">Balance After</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-brand-border">
                            {history.map((h, idx) => (
                              <tr key={h.id || idx}>
                                <td className="px-2.5 py-1 font-mono text-brand-primary font-bold">{h.paymentCode || `PAY-${idx + 1}`}</td>
                                <td className="px-2.5 py-1 whitespace-nowrap">{String(h.paymentDate || h.createdAt || '').slice(0, 10)}</td>
                                <td className="px-2.5 py-1">{h.paymentMode || 'NEFT'}</td>
                                <td className="px-2.5 py-1 text-right font-bold text-emerald-600">{formatINR(h.paymentAmount || h.amount)}</td>
                                <td className="px-2.5 py-1 text-right font-medium text-slate-700">{formatINR(h.balanceAfter)}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </div>
                  )}

                  <div className="grid grid-cols-2 gap-3 text-xs">
                    <div className="p-2.5 bg-slate-50 rounded-xl">
                      <span className="text-brand-muted block">Buyer</span>
                      <span className="font-bold text-[#1F2937]">
                        {selectedSale.businessName || selectedSale.customerName || selectedSale.vendorName || 'Direct Customer'}
                      </span>
                      {selectedSale.mobile && (
                        <span className="text-brand-muted block mt-0.5">{selectedSale.mobile}</span>
                      )}
                    </div>

                    <div className="p-2.5 bg-slate-50 rounded-xl">
                      <span className="text-brand-muted block">Produce</span>
                      <span className="font-bold text-[#1F2937]">
                        {formatQuantity(selectedSale.quantity || 0, selectedSale.unit || 'Quintal')}
                        {selectedSale.cropName ? ` ${selectedSale.cropName}` : ''}
                      </span>
                      <span className="text-brand-muted block mt-0.5">
                        Rate: {formatINR(selectedSale.rate ?? selectedSale.price ?? 0)}
                      </span>
                    </div>
                  </div>

                  <div className="flex justify-end pt-2 border-t border-brand-border">
                    <button
                      type="button"
                      onClick={() => setSelectedSale(null)}
                      className="px-5 py-2 rounded-xl text-xs font-semibold bg-slate-100 hover:bg-slate-200 text-[#1F2937] cursor-pointer"
                    >
                      Close
                    </button>
                  </div>
                </>
              );
            })()}
          </div>
        </div>
      )}
    </div>
  );
};

export default SalesHistoryPage;
