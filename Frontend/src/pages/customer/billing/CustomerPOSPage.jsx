import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { toast } from 'sonner';
import { useCustomer } from '../context/useCustomer';
import { usePOSProducts } from './hooks/usePOSProducts';
import { usePOSBilling } from './hooks/usePOSBilling';
import { POSHeader } from './components/POSHeader';
import { ProductSearch } from './components/ProductSearch';
import { ProductFilters } from './components/ProductFilters';
import { ProductCatalog } from './components/ProductCatalog';
import BillingCart from './components/BillingCart';
import BillingHistory from './components/BillingHistory';
import InvoicePreview from './components/InvoicePreview';

export default function CustomerPOSPage() {
  const navigate = useNavigate();
  const {
    profile,
    orders,
    ordersLoading,
    loadOrders,
    submitOrderPaymentReference,
  } = useCustomer();

  const [activeView, setActiveView] = useState('pos'); // 'pos' | 'history'

  const {
    filteredProducts,
    distinctCategories,
    loading: productsLoading,
    error: productsError,
    searchQuery,
    setSearchQuery,
    barcodeInput,
    setBarcodeInput,
    productType,
    setProductType,
    selectedCategory,
    setSelectedCategory,
    sellerFilter,
    setSellerFilter,
    refreshCatalog,
    findProductByBarcode,
  } = usePOSProducts();

  const billing = usePOSBilling({
    profile,
    onOrdersCreated: () => loadOrders?.({ force: true }),
  });

  useEffect(() => {
    if (activeView === 'history' && (!orders || orders.length === 0)) {
      loadOrders?.();
    }
  }, [activeView, orders, loadOrders]);

  const handleBarcodeSubmit = (code) => {
    const matched = findProductByBarcode(code);
    if (matched) {
      const added = billing.addProductToBill(matched);
      if (added) {
        setBarcodeInput('');
        toast.success(`Added ${matched.name} to bill.`);
      }
      return true;
    }
    toast.error(`No product found matching "${code}".`);
    return false;
  };

  const handleClearFilters = () => {
    setSearchQuery('');
    setProductType('All');
    setSelectedCategory('All');
    setSellerFilter('All');
  };

  return (
    <div className="min-h-screen bg-[#F5FAF8] p-3 sm:p-5 space-y-4">
      <POSHeader
        billRefNumber={billing.billRefNumber}
        activeView={activeView}
        onToggleView={setActiveView}
        onBackToProfile={() => navigate('/customer/profile')}
      />

      {activeView === 'pos' ? (
        <div className="grid grid-cols-1 lg:grid-cols-12 gap-4 items-start">
          {/* Left 65% Catalog Area (8 of 12 cols on lg) */}
          <div className="lg:col-span-8 space-y-3">
            <ProductSearch
              searchQuery={searchQuery}
              onSearchChange={setSearchQuery}
              barcodeInput={barcodeInput}
              onBarcodeChange={setBarcodeInput}
              onBarcodeSubmit={handleBarcodeSubmit}
            />

            <ProductFilters
              productType={productType}
              onProductTypeChange={setProductType}
              sellerFilter={sellerFilter}
              onSellerFilterChange={setSellerFilter}
              selectedCategory={selectedCategory}
              onCategoryChange={setSelectedCategory}
              categories={distinctCategories}
            />

            <ProductCatalog
              products={filteredProducts}
              loading={productsLoading}
              error={productsError}
              onRetry={refreshCatalog}
              onAddProduct={(prod) => billing.addProductToBill(prod)}
              onClearFilters={handleClearFilters}
            />
          </div>

          {/* Right 35% Sticky Billing Cart (4 of 12 cols on lg) */}
          <div className="lg:col-span-4">
            <BillingCart
              billRefNumber={billing.billRefNumber}
              billItems={billing.billItems}
              summary={billing.summary}
              addresses={profile?.deliveryAddresses || []}
              selectedAddressId={billing.selectedAddressId}
              setSelectedAddressId={billing.setSelectedAddressId}
              paymentMethod={billing.paymentMethod}
              setPaymentMethod={billing.setPaymentMethod}
              paymentMode={billing.paymentMode}
              setPaymentMode={billing.setPaymentMode}
              paidAmountInput={billing.paidAmountInput}
              setPaidAmountInput={billing.setPaidAmountInput}
              transactionReference={billing.transactionReference}
              setTransactionReference={billing.setTransactionReference}
              paymentOptionsLoading={billing.paymentOptionsLoading}
              activeSellerPaymentInfo={billing.activeSellerPaymentInfo}
              isMixedSellerTypes={billing.isMixedSellerTypes}
              submitting={billing.submitting}
              billError={billing.billError}
              onUpdateQty={billing.updateItemQuantity}
              onRemoveItem={billing.removeItem}
              onClearBill={billing.clearBill}
              onSubmitBill={billing.submitBill}
            />
          </div>
        </div>
      ) : (
        <BillingHistory
          orders={orders}
          ordersLoading={ordersLoading}
          customerProfile={profile}
          onRefreshOrders={loadOrders}
          onViewInvoice={(order) => billing.setGeneratedInvoiceOrder(order)}
          onSubmitPaymentReference={submitOrderPaymentReference}
        />
      )}

      {/* Invoice Modal */}
      <InvoicePreview
        order={billing.generatedInvoiceOrder}
        customerProfile={profile}
        onClose={() => billing.setGeneratedInvoiceOrder(null)}
      />
    </div>
  );
}
