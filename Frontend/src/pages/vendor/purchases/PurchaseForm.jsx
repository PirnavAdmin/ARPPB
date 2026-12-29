import { useState, useMemo, useEffect } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  Plus,
  Trash2,
  ShieldCheck,
  RotateCcw,
  Save,
  Send,
  UserCheck,
  History,
  CheckCircle2,
} from 'lucide-react';
import { toast } from 'sonner';
import { useVendor } from '../../../hooks/useVendor';
import VendorFormField, { INPUT_CLASSES } from '../VendorFormField';
import VendorModal from '../VendorModal';
import PurchaseSummary from './PurchaseSummary';
import {
  CROP_VARIETIES,
  QUALITY_GRADES,
} from '../../../utils/constants';
import { fetchVendorMiddlemanByIdApi } from '../../../services/vendorApiService';
import { calculatePurchaseTotals } from '../../../utils/calculations';
import { formatCurrency, formatNumber, maskMobileNumber } from '../../../utils/formatCurrency';
import { getTodayISO, addDaysISO } from '../../../utils/formatDate';

const EMPTY_ITEM = {
  id: 'item-1',
  cropName: '',
  cropVariety: 'Standard',
  availableQuantity: 0,
  purchasedQuantity: '',
  unit: 'Quintal',
  pricePerUnit: '',
  qualityGrade: 'Grade A (Export / Premium)',
};

export function PurchaseForm({
  supplierCategory = 'Farmer',
  initialSupplierId = '',
  onSuccess = null,
  onCancel = null,
}) {
  const isFarmer = supplierCategory === 'Farmer';
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const preselectedId =
    initialSupplierId || searchParams.get(isFarmer ? 'farmerId' : 'middlemanId') || '';

  const {
    farmers,
    middlemen,
    purchases,
    createPurchase,
    verifyTransactionOtp,
    resendTransactionOtp,
  } = useVendor();

  const suppliersList = useMemo(
    () =>
      (isFarmer ? farmers : middlemen).filter((s) => s.status === 'Active'),
    [isFarmer, farmers, middlemen]
  );

  const [supplierSearch, setSupplierSearch] = useState('');
  const [selectedSupplierId, setSelectedSupplierId] = useState(
    preselectedId || suppliersList[0]?.id || ''
  );

  useEffect(() => {
    if (preselectedId) {
      setSelectedSupplierId(preselectedId);
    } else if (!selectedSupplierId && suppliersList.length > 0) {
      setSelectedSupplierId(suppliersList[0].id);
    }
  }, [preselectedId, selectedSupplierId, suppliersList]);

  const selectedSupplier = useMemo(
    () => suppliersList.find((s) => s.id === selectedSupplierId) || null,
    [suppliersList, selectedSupplierId]
  );

  const filteredSupplierOptions = useMemo(() => {
    const q = supplierSearch.trim().toLowerCase();
    if (!q) return suppliersList;
    return suppliersList.filter((s) => {
      const name = isFarmer ? s.farmerName : s.businessName;
      return (
        s.id.toLowerCase().includes(q) ||
        name.toLowerCase().includes(q) ||
        s.mobileNumber.includes(q) ||
        s.district.toLowerCase().includes(q)
      );
    });
  }, [suppliersList, supplierSearch, isFarmer]);

  // Live Middleman inventory loaded from existing GET /api/v1/vendor/partners/middlemen/{id}
  const [liveMiddlemanProducts, setLiveMiddlemanProducts] = useState([]);
  const [loadingMiddlemanStock, setLoadingMiddlemanStock] = useState(false);

  useEffect(() => {
    let cancelled = false;
    if (isFarmer || !selectedSupplier) {
      setLiveMiddlemanProducts([]);
      setLoadingMiddlemanStock(false);
      return;
    }

    const summaryProducts = Array.isArray(selectedSupplier.availableProducts)
      ? selectedSupplier.availableProducts.filter((p) => Number(p.availableQuantity) > 0)
      : [];
    setLiveMiddlemanProducts(summaryProducts);

    const lookupId = selectedSupplier.middlemanCode || selectedSupplier.id || selectedSupplier.rawId;
    if (!lookupId) return;

    setLoadingMiddlemanStock(true);
    fetchVendorMiddlemanByIdApi(lookupId)
      .then((detail) => {
        if (cancelled) return;
        const fresh = Array.isArray(detail?.availableProducts)
          ? detail.availableProducts.filter((p) => Number(p.availableQuantity) > 0)
          : summaryProducts;
        setLiveMiddlemanProducts(fresh);
      })
      .catch(() => {
        if (!cancelled) setLiveMiddlemanProducts(summaryProducts);
      })
      .finally(() => {
        if (!cancelled) setLoadingMiddlemanStock(false);
      });

    return () => {
      cancelled = true;
    };
  }, [isFarmer, selectedSupplier]);

  // Eligible crops/products strictly derived from the selected seller
  const farmerRegisteredCrops = useMemo(() => {
    if (!isFarmer || !selectedSupplier) return [];
    const details = Array.isArray(selectedSupplier.registeredCropDetails)
      ? selectedSupplier.registeredCropDetails
      : [];
    if (details.length > 0) {
      const seen = new Set();
      return details.filter((c) => {
        const key = String(c.cropName || '').trim().toLowerCase();
        if (!key || seen.has(key)) return false;
        seen.add(key);
        return true;
      });
    }
    const rawNames = Array.isArray(selectedSupplier.availableCrops) ? selectedSupplier.availableCrops : [];
    const seen = new Set();
    return rawNames
      .map((name) => String(name || '').trim())
      .filter((name) => {
        const key = name.toLowerCase();
        if (!key || seen.has(key)) return false;
        seen.add(key);
        return true;
      })
      .map((cropName) => ({
        cropName,
        cropVariety: CROP_VARIETIES[cropName]?.[0] || 'Standard',
        unit: 'Quintal',
        expectedPrice: 0,
        qualityGrade: 'Grade A (Export / Premium)',
      }));
  }, [isFarmer, selectedSupplier]);

  const buildDefaultLineItem = (suffix = '1') => {
    if (isFarmer) {
      const firstCrop = farmerRegisteredCrops.length === 1 ? farmerRegisteredCrops[0] : null;
      return {
        ...EMPTY_ITEM,
        id: `item-${suffix}`,
        cropName: firstCrop?.cropName || '',
        cropVariety: firstCrop?.cropVariety || 'Standard',
        availableQuantity: 0,
        unit: firstCrop?.unit || 'Quintal',
        pricePerUnit: firstCrop?.expectedPrice > 0 ? String(firstCrop.expectedPrice) : '',
      };
    }
    const firstProd = liveMiddlemanProducts.length === 1 ? liveMiddlemanProducts[0] : null;
    return {
      ...EMPTY_ITEM,
      id: `item-${suffix}`,
      cropName: firstProd?.cropName || '',
      cropVariety: firstProd?.cropVariety || 'Standard',
      availableQuantity: firstProd ? Number(firstProd.availableQuantity) : 0,
      unit: firstProd?.unit || 'Quintal',
      pricePerUnit: firstProd?.averageRate > 0 ? String(firstProd.averageRate) : '',
    };
  };

  // Line Items State
  const [items, setItems] = useState([{ ...EMPTY_ITEM }]);

  // Reset line items whenever supplier changes so stale products from previous seller never leak
  useEffect(() => {
    setItems([buildDefaultLineItem(String(Date.now()))]);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selectedSupplierId, supplierCategory]);

  // Keep auto-filled availableQuantity synced when fresh Middleman stock loads
  useEffect(() => {
    if (isFarmer) return;
    setItems((prev) =>
      prev.map((item) => {
        if (!item.cropName) return item;
        const matched = liveMiddlemanProducts.find(
          (p) => p.cropName.trim().toLowerCase() === item.cropName.trim().toLowerCase()
        );
        if (!matched) {
          return { ...item, cropName: '', availableQuantity: 0 };
        }
        return {
          ...item,
          availableQuantity: Number(matched.availableQuantity) || 0,
          unit: matched.unit || item.unit || 'Quintal',
        };
      })
    );
  }, [isFarmer, liveMiddlemanProducts]);

  // Additional Charges State (Middleman purchases only; excluded from Farmer purchases)
  const [charges, setCharges] = useState({
    transportationCharges: 0,
    loadingCharges: 0,
    unloadingCharges: 0,
    hamali: 0,
    commission: 0,
    otherCharges: 0,
  });

  // Farmer Payment Status & Mode (Vendor -> Farmer product payment only)
  const [farmerPaymentStatus, setFarmerPaymentStatus] = useState('Pending');
  const [farmerPaymentMode, setFarmerPaymentMode] = useState('Bank Transfer');

  // Transaction Details State
  const [purchaseDate, setPurchaseDate] = useState(getTodayISO());
  const [expectedPaymentDate, setExpectedPaymentDate] = useState(addDaysISO(getTodayISO(), 14));
  const [deliveryLocation, setDeliveryLocation] = useState('');
  const [expectedDeliveryDate, setExpectedDeliveryDate] = useState(addDaysISO(getTodayISO(), 1));
  const [notes, setNotes] = useState('');

  // Post-Submission OTP Modal State
  const [submittedResult, setSubmittedResult] = useState(null);
  const [enteredOtp, setEnteredOtp] = useState('');

  const calc = useMemo(
    () => calculatePurchaseTotals(items, isFarmer ? {} : charges),
    [items, isFarmer, charges]
  );

  // Supplier contextual history
  const supplierPastPurchases = useMemo(() => {
    if (!selectedSupplier) return [];
    return purchases.filter(
      (p) =>
        p.supplierCategory === supplierCategory &&
        p.supplierId === selectedSupplier.id &&
        p.status === 'Confirmed'
    );
  }, [purchases, supplierCategory, selectedSupplier]);

  const handleItemChange = (index, field, value) => {
    setItems((prev) =>
      prev.map((item, idx) => {
        if (idx !== index) return item;
        const updated = { ...item, [field]: value };
        if (field === 'cropName') {
          if (isFarmer) {
            const reg = farmerRegisteredCrops.find(
              (c) => c.cropName.trim().toLowerCase() === String(value || '').trim().toLowerCase()
            );
            const varieties = CROP_VARIETIES[value] || [];
            updated.cropVariety = reg?.cropVariety || varieties[0] || 'Standard';
            updated.availableQuantity = 0;
            if (reg?.unit) updated.unit = reg.unit;
            if (reg?.expectedPrice > 0 && !item.pricePerUnit) {
              updated.pricePerUnit = String(reg.expectedPrice);
            }
          } else {
            const stockItem = liveMiddlemanProducts.find(
              (p) => p.cropName.trim().toLowerCase() === String(value || '').trim().toLowerCase()
            );
            if (stockItem) {
              updated.cropVariety = stockItem.cropVariety || 'Standard';
              updated.availableQuantity = Number(stockItem.availableQuantity) || 0;
              updated.unit = stockItem.unit || 'Quintal';
              if (stockItem.averageRate > 0) {
                updated.pricePerUnit = String(stockItem.averageRate);
              }
            } else {
              updated.cropVariety = 'Standard';
              updated.availableQuantity = 0;
            }
          }
        }
        return updated;
      })
    );
  };

  const addLineItem = () => {
    setItems((prev) => [...prev, buildDefaultLineItem(String(Date.now()))]);
  };

  const removeLineItem = (index) => {
    if (items.length <= 1) return;
    setItems((prev) => prev.filter((_, idx) => idx !== index));
  };

  const handleChargeChange = (field, value) => {
    setCharges((prev) => ({ ...prev, [field]: value }));
  };

  const handleReset = () => {
    setItems([{ ...EMPTY_ITEM }]);
    setCharges({
      transportationCharges: 0,
      loadingCharges: 0,
      unloadingCharges: 0,
      hamali: 0,
      commission: 0,
      otherCharges: 0,
    });
    setFarmerPaymentStatus('Pending');
    setFarmerPaymentMode('Bank Transfer');
    setPurchaseDate(getTodayISO());
    setExpectedPaymentDate(addDaysISO(getTodayISO(), 14));
    setExpectedDeliveryDate(addDaysISO(getTodayISO(), 1));
    setNotes('');
    toast.info('Purchase form reset.');
  };

  const validateAndBuildPayload = () => {
    if (!selectedSupplier) {
      toast.error(`Please select a ${supplierCategory} before submitting.`);
      return null;
    }

    const combinedMiddlemanQtyByCrop = new Map();
    for (const item of calc.lineItems) {
      if (!item.cropName) {
        toast.error(
          isFarmer
            ? 'Please select a registered crop from the farmer.'
            : 'Please select an available product from the middleman.'
        );
        return null;
      }
      const qty = Number(item.purchasedQuantity);
      if (!Number.isFinite(qty) || qty <= 0) {
        toast.error(`Order Quantity for ${item.cropName} must be greater than zero.`);
        return null;
      }
      if (!isFarmer) {
        const matchedProd = liveMiddlemanProducts.find(
          (p) => p.cropName.trim().toLowerCase() === item.cropName.trim().toLowerCase()
        );
        const avail = matchedProd ? Number(matchedProd.availableQuantity) : Number(item.availableQuantity || 0);
        const unitLabel = matchedProd?.unit || item.unit || 'Quintal';
        const cropKey = item.cropName.trim().toLowerCase();
        const totalForCrop = (combinedMiddlemanQtyByCrop.get(cropKey) || 0) + qty;
        combinedMiddlemanQtyByCrop.set(cropKey, totalForCrop);

        if (avail <= 0 || totalForCrop > avail) {
          toast.error(`Insufficient available stock. Only ${avail} ${unitLabel} are available.`);
          return null;
        }
      }
      if (Number(item.pricePerUnit) <= 0) {
        toast.error(`Price per Unit for ${item.cropName} must be greater than zero.`);
        return null;
      }
    }

    return {
      supplierCategory,
      supplierId: selectedSupplier.id,
      supplierRawId: selectedSupplier.rawId || selectedSupplier.id,
      supplierName: isFarmer ? selectedSupplier.farmerName : selectedSupplier.businessName,
      ownerName: isFarmer ? '' : selectedSupplier.ownerName,
      mobileNumber: selectedSupplier.mobileNumber,
      email: selectedSupplier.email || '',
      gstNumber: selectedSupplier.gstNumber || '',
      village: selectedSupplier.village || '',
      mandal: selectedSupplier.mandal || '',
      district: selectedSupplier.district || '',
      state: selectedSupplier.state || 'Andhra Pradesh',
      address: selectedSupplier.address || '',
      items: calc.lineItems,
      charges: isFarmer ? {} : charges,
      farmerPaymentStatus: isFarmer ? farmerPaymentStatus : 'Pending',
      farmerPaymentMode: isFarmer ? farmerPaymentMode : null,
      chargeAllocations: [],
      purchaseDate,
      expectedPaymentDate,
      deliveryLocation,
      expectedDeliveryDate,
      notes,
    };
  };

  const directoryPath = isFarmer ? '/vendor/farmers' : '/vendor/middlemen';

  const handleSaveDraft = async () => {
    const payload = validateAndBuildPayload();
    if (!payload) return;
    const res = await createPurchase(payload, true);
    if (!res?.purchase) return;
    if (onSuccess) {
      onSuccess(res.purchase);
    } else {
      navigate(directoryPath);
    }
  };

  const handleSubmitPurchase = async (e) => {
    e.preventDefault();
    const payload = validateAndBuildPayload();
    if (!payload) return;
    const res = await createPurchase(payload, false);
    if (res && res.purchase) {
      setSubmittedResult(res);
      setEnteredOtp('');
    }
  };

  const handleConfirmOtpNow = async (e) => {
    e.preventDefault();
    if (!submittedResult) return;
    const res = await verifyTransactionOtp(
      submittedResult.otpId || submittedResult.purchase?.id,
      enteredOtp
    );
    if (res?.success) {
      const createdPurchase = submittedResult.purchase;
      setSubmittedResult(null);
      if (onSuccess) {
        onSuccess(createdPurchase);
      } else {
        navigate(`${directoryPath}?purchaseId=${createdPurchase.id}`);
      }
    }
  };

  return (
    <>
    <form onSubmit={handleSubmitPurchase} className="grid grid-cols-1 xl:grid-cols-3 gap-6">
      <div className="xl:col-span-2 space-y-6">
        {/* SECTION A – SUPPLIER DETAILS */}
        <section className="bg-brand-surface rounded-2xl border border-brand-border p-5 shadow-2xs space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-brand-border pb-3">
            <div className="flex items-center gap-2.5">
              <span className="px-2.5 py-0.5 rounded-md bg-brand-light text-brand-primary text-xs font-bold">
                Section A
              </span>
              <h2 className="text-base font-bold text-brand-primary">
                Supplier Details ({supplierCategory})
              </h2>
            </div>
            <button
              type="button"
              onClick={() => navigate(isFarmer ? '/vendor/farmers' : '/vendor/middlemen')}
              className="text-xs font-semibold text-brand-primary hover:underline cursor-pointer"
            >
              + Register New {supplierCategory}
            </button>
          </div>

          {/* Searchable Supplier Selector */}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <VendorFormField
              label={`Search & Filter ${supplierCategory}`}
              id="supplier-search"
            >
              <input
                id="supplier-search"
                type="text"
                value={supplierSearch}
                onChange={(e) => setSupplierSearch(e.target.value)}
                placeholder={`Filter by ${supplierCategory} name, ID, or mobile...`}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField
              label={`Select ${supplierCategory}`}
              id="supplier-select"
              required
            >
              <select
                id="supplier-select"
                value={selectedSupplierId}
                onChange={(e) => setSelectedSupplierId(e.target.value)}
                className={INPUT_CLASSES}
              >
                {filteredSupplierOptions.map((s) => (
                  <option key={s.id} value={s.id}>
                    {isFarmer
                      ? `${s.farmerName} (${s.id}) – ${s.village}, ${s.district}`
                      : `${s.businessName} (${s.id}) – ${s.ownerName}`}
                  </option>
                ))}
              </select>
            </VendorFormField>
          </div>

          {/* Auto-populated Supplier Fields */}
          {selectedSupplier && (
            <>
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 pt-2">
                <VendorFormField label={`${supplierCategory} ID`} id="ro-id">
                  <input
                    id="ro-id"
                    readOnly
                    disabled
                    value={selectedSupplier.id}
                    className={`${INPUT_CLASSES} font-mono font-bold text-brand-primary`}
                  />
                </VendorFormField>

                <VendorFormField
                  label={isFarmer ? 'Farmer Name' : 'Business Name'}
                  id="ro-name"
                >
                  <input
                    id="ro-name"
                    readOnly
                    disabled
                    value={
                      isFarmer
                        ? selectedSupplier.farmerName
                        : selectedSupplier.businessName
                    }
                    className={INPUT_CLASSES}
                  />
                </VendorFormField>

                {!isFarmer && (
                  <VendorFormField label="Owner Name" id="ro-owner">
                    <input
                      id="ro-owner"
                      readOnly
                      disabled
                      value={selectedSupplier.ownerName || ''}
                      className={INPUT_CLASSES}
                    />
                  </VendorFormField>
                )}

                <VendorFormField label="Mobile Number" id="ro-mobile">
                  <input
                    id="ro-mobile"
                    readOnly
                    disabled
                    value={`+91 ${selectedSupplier.mobileNumber}`}
                    className={INPUT_CLASSES}
                  />
                </VendorFormField>

                {isFarmer ? (
                  <>
                    <VendorFormField label="Village" id="ro-village">
                      <input
                        id="ro-village"
                        readOnly
                        disabled
                        value={selectedSupplier.village || '—'}
                        className={INPUT_CLASSES}
                      />
                    </VendorFormField>
                    <VendorFormField label="Mandal" id="ro-mandal">
                      <input
                        id="ro-mandal"
                        readOnly
                        disabled
                        value={selectedSupplier.mandal || '—'}
                        className={INPUT_CLASSES}
                      />
                    </VendorFormField>
                  </>
                ) : (
                  <>
                    <VendorFormField label="Email" id="ro-email">
                      <input
                        id="ro-email"
                        readOnly
                        disabled
                        value={selectedSupplier.email || '—'}
                        className={INPUT_CLASSES}
                      />
                    </VendorFormField>
                    <VendorFormField label="GST Number" id="ro-gst">
                      <input
                        id="ro-gst"
                        readOnly
                        disabled
                        value={selectedSupplier.gstNumber || 'Unregistered'}
                        className={INPUT_CLASSES}
                      />
                    </VendorFormField>
                  </>
                )}

                <VendorFormField label="District" id="ro-district">
                  <input
                    id="ro-district"
                    readOnly
                    disabled
                    value={selectedSupplier.district}
                    className={INPUT_CLASSES}
                  />
                </VendorFormField>

                <VendorFormField label="State" id="ro-state">
                  <input
                    id="ro-state"
                    readOnly
                    disabled
                    value={selectedSupplier.state}
                    className={INPUT_CLASSES}
                  />
                </VendorFormField>

                <VendorFormField
                  label={isFarmer ? 'Farmer Location' : 'Address'}
                  id="ro-location"
                  className="col-span-2"
                >
                  <input
                    id="ro-location"
                    readOnly
                    disabled
                    value={
                      selectedSupplier.address ||
                      `${selectedSupplier.village}, ${selectedSupplier.district}, ${selectedSupplier.state}`
                    }
                    className={INPUT_CLASSES}
                  />
                </VendorFormField>
              </div>

              {/* Contextual Supplier Purchase History & Outstanding Balance */}
              <div className="p-3.5 rounded-xl bg-brand-light/40 border border-brand-secondary/30 flex flex-wrap items-center justify-between gap-3 text-xs">
                <div className="flex items-center gap-2 text-brand-primary font-semibold">
                  <UserCheck className="w-4 h-4" />
                  <span>
                    Contextual Account Standing for{' '}
                    {isFarmer
                      ? selectedSupplier.farmerName
                      : selectedSupplier.businessName}
                  </span>
                </div>
                <div className="flex flex-wrap items-center gap-4">
                  <span>
                    Past Confirmed Purchases:{' '}
                    <strong className="text-brand-primary">
                      {supplierPastPurchases.length} ({formatNumber(selectedSupplier.totalQuantity)} Qtl)
                    </strong>
                  </span>
                  <span>
                    Cumulative Value:{' '}
                    <strong className="text-brand-text">
                      {formatCurrency(
                        isFarmer
                          ? selectedSupplier.totalPurchaseValue
                          : selectedSupplier.purchaseValue
                      )}
                    </strong>
                  </span>
                  <span>
                    Outstanding Payable:{' '}
                    <strong className="text-brand-warning">
                      {formatCurrency(
                        isFarmer
                          ? selectedSupplier.pendingPayables
                          : selectedSupplier.outstandingPayables
                      )}
                    </strong>
                  </span>
                </div>
              </div>
            </>
          )}
        </section>

        {/* SECTION B – RAW MATERIAL DETAILS (MULTI-LINE ITEMS) */}
        <section className="bg-brand-surface rounded-2xl border border-brand-border p-5 shadow-2xs space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-brand-border pb-3">
            <div className="flex items-center gap-2.5">
              <span className="px-2.5 py-0.5 rounded-md bg-brand-light text-brand-primary text-xs font-bold">
                Section B
              </span>
              <h2 className="text-base font-bold text-brand-primary">
                Raw Material Details
              </h2>
            </div>

            <button
              type="button"
              onClick={addLineItem}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-brand-light text-brand-primary hover:bg-brand-secondary hover:text-white text-xs font-semibold transition-colors cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5" />
              Add Crop Line Item
            </button>
          </div>

          <div className="space-y-4">
            {calc.lineItems.map((item, idx) => {
              const eligibleNames = isFarmer
                ? farmerRegisteredCrops.map((c) => c.cropName)
                : liveMiddlemanProducts.map((p) => p.cropName);
              const matchedStock = !isFarmer
                ? liveMiddlemanProducts.find(
                    (p) => p.cropName.trim().toLowerCase() === String(item.cropName || '').trim().toLowerCase()
                  )
                : null;
              const liveAvail = matchedStock ? Number(matchedStock.availableQuantity) : Number(item.availableQuantity || 0);
              const qtyNum = Number(item.purchasedQuantity || 0);
              const isOverMiddlemanStock = !isFarmer && item.cropName && qtyNum > liveAvail;
              const varieties = [
                ...new Set(
                  [
                    item.cropVariety,
                    ...(CROP_VARIETIES[item.cropName] || []),
                    'Standard',
                  ].filter(Boolean)
                ),
              ];
              return (
                <div
                  key={item.id || idx}
                  className="p-4 rounded-xl bg-brand-background/70 border border-brand-border space-y-3"
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-bold text-brand-primary uppercase">
                      Crop Lot #{idx + 1}
                    </span>
                    {items.length > 1 && (
                      <button
                        type="button"
                        onClick={() => removeLineItem(idx)}
                        className="inline-flex items-center gap-1 text-xs font-semibold text-brand-error hover:underline cursor-pointer"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                        Remove Lot
                      </button>
                    )}
                  </div>

                  <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
                    <VendorFormField
                      label={isFarmer ? 'Registered Crop' : 'Available Product'}
                      id={`crop-${idx}`}
                      required
                    >
                      <select
                        id={`crop-${idx}`}
                        value={item.cropName}
                        disabled={eligibleNames.length === 0 || (!isFarmer && loadingMiddlemanStock)}
                        onChange={(e) => handleItemChange(idx, 'cropName', e.target.value)}
                        className={INPUT_CLASSES}
                      >
                        <option value="">
                          {!isFarmer && loadingMiddlemanStock
                            ? 'Loading middleman inventory...'
                            : eligibleNames.length === 0
                            ? isFarmer
                              ? 'No registered crops for this farmer'
                              : 'No available stock in middleman inventory'
                            : isFarmer
                            ? '-- Select Registered Crop --'
                            : '-- Select Available Product --'}
                        </option>
                        {eligibleNames.map((c) => {
                          const stockInfo = !isFarmer
                            ? liveMiddlemanProducts.find((p) => p.cropName === c)
                            : null;
                          return (
                            <option key={c} value={c}>
                              {stockInfo
                                ? `${c} (${formatNumber(stockInfo.availableQuantity)} ${stockInfo.unit})`
                                : c}
                            </option>
                          );
                        })}
                      </select>
                    </VendorFormField>

                    <VendorFormField label="Crop Variety" id={`variety-${idx}`}>
                      <select
                        id={`variety-${idx}`}
                        value={item.cropVariety}
                        onChange={(e) => handleItemChange(idx, 'cropVariety', e.target.value)}
                        className={INPUT_CLASSES}
                      >
                        {varieties.map((v) => (
                          <option key={v} value={v}>
                            {v}
                          </option>
                        ))}
                      </select>
                    </VendorFormField>

                    {/* Available Quantity: Auto-populated read-only for Middleman; omitted for Farmer */}
                    {!isFarmer && (
                      <VendorFormField label="Available Stock (Auto-filled)" id={`avail-${idx}`}>
                        <input
                          id={`avail-${idx}`}
                          type="text"
                          readOnly
                          disabled
                          value={
                            item.cropName
                              ? `${formatNumber(liveAvail)} ${matchedStock?.unit || item.unit || 'Quintal'}`
                              : 'Select a product'
                          }
                          className={`${INPUT_CLASSES} font-bold text-brand-primary bg-brand-light/40`}
                        />
                      </VendorFormField>
                    )}

                    <VendorFormField
                      label="Order Quantity"
                      id={`qty-${idx}`}
                      required
                    >
                      <input
                        id={`qty-${idx}`}
                        type="number"
                        min="0.01"
                        max={!isFarmer && liveAvail > 0 ? liveAvail : undefined}
                        step="0.01"
                        required
                        value={item.purchasedQuantity}
                        onChange={(e) =>
                          handleItemChange(idx, 'purchasedQuantity', e.target.value)
                        }
                        placeholder="Enter quantity"
                        className={`${INPUT_CLASSES} ${
                          isOverMiddlemanStock ? 'border-brand-error ring-1 ring-brand-error' : ''
                        }`}
                      />
                      {isOverMiddlemanStock && (
                        <p className="text-[11px] font-semibold text-brand-error mt-1">
                          Insufficient available stock. Only {formatNumber(liveAvail)}{' '}
                          {matchedStock?.unit || item.unit || 'Quintal'} are available.
                        </p>
                      )}
                    </VendorFormField>

                    <VendorFormField label="Unit" id={`unit-${idx}`}>
                      <select
                        id={`unit-${idx}`}
                        value={item.unit}
                        disabled={!isFarmer && Boolean(matchedStock?.unit)}
                        onChange={(e) => handleItemChange(idx, 'unit', e.target.value)}
                        className={INPUT_CLASSES}
                      >
                        {['Kg', 'Quintal', 'Ton', 'Bag'].map((u) => (
                          <option key={u} value={u}>
                            {u}
                          </option>
                        ))}
                      </select>
                    </VendorFormField>

                    <VendorFormField
                      label="Price per Unit (₹)"
                      id={`rate-${idx}`}
                      required
                    >
                      <input
                        id={`rate-${idx}`}
                        type="number"
                        min="1"
                        step="0.01"
                        required
                        value={item.pricePerUnit}
                        onChange={(e) =>
                          handleItemChange(idx, 'pricePerUnit', e.target.value)
                        }
                        className={INPUT_CLASSES}
                      />
                    </VendorFormField>

                    <VendorFormField label="Quality Grade" id={`grade-${idx}`}>
                      <select
                        id={`grade-${idx}`}
                        value={item.qualityGrade}
                        onChange={(e) => handleItemChange(idx, 'qualityGrade', e.target.value)}
                        className={INPUT_CLASSES}
                      >
                        {QUALITY_GRADES.map((g) => (
                          <option key={g} value={g}>
                            {g}
                          </option>
                        ))}
                      </select>
                    </VendorFormField>

                    <VendorFormField label="Subtotal (Qty × Price)" id={`sub-${idx}`}>
                      <input
                        id={`sub-${idx}`}
                        readOnly
                        disabled
                        value={formatCurrency(item.subtotal)}
                        className={`${INPUT_CLASSES} font-bold text-brand-primary bg-brand-light/40`}
                      />
                    </VendorFormField>
                  </div>
                </div>
              );
            })}
          </div>
        </section>

        {/* SECTION C – ADDITIONAL CHARGES (Middleman purchases only; excluded from Farmer purchases) */}
        {!isFarmer && (
        <section className="bg-brand-surface rounded-2xl border border-brand-border p-5 shadow-2xs space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-brand-border pb-3">
            <div className="flex items-center gap-2.5">
              <span className="px-2.5 py-0.5 rounded-md bg-brand-light text-brand-primary text-xs font-bold">
                Section C
              </span>
              <h2 className="text-base font-bold text-brand-primary">Additional Charges</h2>
            </div>
            <span className="text-xs font-bold text-brand-primary">
              Live Charge Total: {formatCurrency(calc.totalCharges)}
            </span>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
            <VendorFormField label="Transportation Charges (₹)" id="chg-trans">
              <input
                id="chg-trans"
                type="number"
                min="0"
                step="10"
                value={charges.transportationCharges}
                onChange={(e) => handleChargeChange('transportationCharges', e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Loading Charges (₹)" id="chg-load">
              <input
                id="chg-load"
                type="number"
                min="0"
                step="10"
                value={charges.loadingCharges}
                onChange={(e) => handleChargeChange('loadingCharges', e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Unloading Charges (₹)" id="chg-unload">
              <input
                id="chg-unload"
                type="number"
                min="0"
                step="10"
                value={charges.unloadingCharges}
                onChange={(e) => handleChargeChange('unloadingCharges', e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Commission (₹)" id="chg-comm">
              <input
                id="chg-comm"
                type="number"
                min="0"
                step="10"
                value={charges.commission}
                onChange={(e) => handleChargeChange('commission', e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Other Charges (₹)" id="chg-other">
              <input
                id="chg-other"
                type="number"
                min="0"
                step="10"
                value={charges.otherCharges}
                onChange={(e) => handleChargeChange('otherCharges', e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>
          </div>
        </section>
        )}

        {/* TRANSACTION DETAILS */}
        <section className="bg-brand-surface rounded-2xl border border-brand-border p-5 shadow-2xs space-y-4">
          <div className="flex items-center gap-2.5 border-b border-brand-border pb-3">
            <span className="px-2.5 py-0.5 rounded-md bg-brand-light text-brand-primary text-xs font-bold">
              {isFarmer ? 'Section C' : 'Section D'}
            </span>
            <h2 className="text-base font-bold text-brand-primary">Transaction Details</h2>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
            {isFarmer ? (
              <>
                <VendorFormField label="Farmer Payable (Product Subtotal)" id="txn-farmer-pay">
                  <input
                    id="txn-farmer-pay"
                    readOnly
                    disabled
                    value={formatCurrency(calc.farmerPayable)}
                    className={`${INPUT_CLASSES} font-bold text-emerald-700 bg-emerald-50/70`}
                  />
                </VendorFormField>
                <VendorFormField label="Farmer Payment Status" id="txn-farmer-st">
                  <select
                    id="txn-farmer-st"
                    value={farmerPaymentStatus}
                    onChange={(e) => setFarmerPaymentStatus(e.target.value)}
                    className={INPUT_CLASSES}
                  >
                    <option value="Pending">Pending (Payable Due)</option>
                    <option value="Paid">Paid</option>
                  </select>
                </VendorFormField>
                <VendorFormField label="Farmer Payment Mode" id="txn-farmer-md">
                  <select
                    id="txn-farmer-md"
                    value={farmerPaymentMode}
                    onChange={(e) => setFarmerPaymentMode(e.target.value)}
                    className={INPUT_CLASSES}
                  >
                    <option value="Bank Transfer">Bank Transfer (NEFT/RTGS)</option>
                    <option value="UPI">UPI</option>
                    <option value="Cash">Cash</option>
                    <option value="Cheque">Cheque</option>
                  </select>
                </VendorFormField>
              </>
            ) : (
              <VendorFormField label="Total Purchase Amount" id="txn-total">
                <input
                  id="txn-total"
                  readOnly
                  disabled
                  value={formatCurrency(calc.totalPurchaseAmount)}
                  className={`${INPUT_CLASSES} font-bold text-brand-primary bg-brand-light/40`}
                />
              </VendorFormField>
            )}

            <VendorFormField label="Purchase Date" id="txn-date" required>
              <input
                id="txn-date"
                type="date"
                required
                value={purchaseDate}
                onChange={(e) => setPurchaseDate(e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Expected Payment Date" id="txn-paydate" required>
              <input
                id="txn-paydate"
                type="date"
                required
                value={expectedPaymentDate}
                onChange={(e) => setExpectedPaymentDate(e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Delivery Location" id="txn-loc" className="sm:col-span-2">
              <input
                id="txn-loc"
                type="text"
                value={deliveryLocation}
                onChange={(e) => setDeliveryLocation(e.target.value)}
                placeholder="Godown / Silo Bay"
                className={INPUT_CLASSES}
              />
            </VendorFormField>

            <VendorFormField label="Expected Delivery Date" id="txn-deldate">
              <input
                id="txn-deldate"
                type="date"
                value={expectedDeliveryDate}
                onChange={(e) => setExpectedDeliveryDate(e.target.value)}
                className={INPUT_CLASSES}
              />
            </VendorFormField>
          </div>

          <VendorFormField label="Procurement Notes / Weighbridge Remarks" id="txn-notes">
            <textarea
              id="txn-notes"
              rows={2}
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              placeholder="Enter moisture reading, gunny bag count, vehicle number, or quality remarks..."
              className={INPUT_CLASSES}
            />
          </VendorFormField>

          {/* Form Actions */}
          <div className="flex flex-wrap items-center justify-between gap-3 pt-4 border-t border-brand-border">
            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={handleReset}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold bg-brand-background border border-brand-border text-brand-text hover:bg-brand-light hover:text-brand-primary transition-colors cursor-pointer"
              >
                <RotateCcw className="w-3.5 h-3.5" />
                Reset Form
              </button>
              <button
                type="button"
                onClick={() => {
                  if (onCancel) {
                    onCancel();
                  } else {
                    navigate(directoryPath);
                  }
                }}
                className="px-3.5 py-2 rounded-xl text-xs font-semibold bg-brand-background border border-brand-border text-brand-muted hover:text-brand-text transition-colors cursor-pointer"
              >
                Cancel
              </button>
            </div>

            <div className="flex items-center gap-2.5">
              <button
                type="button"
                onClick={handleSaveDraft}
                className="inline-flex items-center gap-1.5 px-4 py-2.5 rounded-xl text-xs font-semibold bg-brand-light text-brand-primary hover:bg-brand-secondary hover:text-white transition-colors cursor-pointer"
              >
                <Save className="w-4 h-4" />
                Save Draft
              </button>
              <button
                type="submit"
                className="inline-flex items-center gap-1.5 px-5 py-2.5 rounded-xl text-xs font-semibold bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer shadow-sm"
              >
                <Send className="w-4 h-4" />
                Submit Purchase &amp; Send OTP
              </button>
            </div>
          </div>
        </section>
      </div>

      {/* RIGHT COLUMN: SECTION E – PURCHASE SUMMARY */}
      <div>
        <PurchaseSummary
          supplierCategory={supplierCategory}
          selectedSupplier={selectedSupplier}
          calc={calc}
          purchaseDate={purchaseDate}
          expectedPaymentDate={expectedPaymentDate}
          deliveryLocation={deliveryLocation}
        />
      </div>
    </form>

      {/* POST-SUBMISSION OTP CONFIRMATION MODAL */}
      <VendorModal
        isOpen={Boolean(submittedResult)}
        onClose={() => {
          const createdPurchase = submittedResult?.purchase;
          setSubmittedResult(null);
          if (onSuccess) {
            onSuccess(createdPurchase);
          } else if (createdPurchase?.id) {
            navigate(`${directoryPath}?purchaseId=${createdPurchase.id}`);
          }
        }}
        title={`OTP Confirmation – ${submittedResult?.purchase?.id || ''}`}
        subtitle={`${supplierCategory} Purchase recorded. Verify OTP to confirm transaction.`}
        size="md"
      >
        {submittedResult && (
          <div className="space-y-4">
            <div className="p-4 rounded-xl bg-brand-light/50 border border-brand-secondary/40 space-y-2 text-xs">
              <div className="flex items-center justify-between">
                <span className="font-bold text-brand-primary uppercase">
                  OTP Delivery Status: SENT
                </span>
                <span className="px-2 py-0.5 rounded bg-brand-primary text-white font-mono font-bold">
                  {submittedResult.otpId || submittedResult.purchase?.id}
                </span>
              </div>
              <p className="text-brand-text">
                A 6-digit verification code has been generated for{' '}
                <strong>{submittedResult.purchase.supplierName}</strong> (
                {maskMobileNumber(submittedResult.purchase.mobileNumber)}).
              </p>
              {submittedResult.demoOtpCode ? (
                <div className="pt-2 border-t border-brand-secondary/30 flex items-center justify-between">
                  <span className="font-semibold text-brand-primary">
                    Development OTP Code:
                  </span>
                  <code className="px-3 py-1 rounded-lg bg-white border border-brand-primary text-brand-primary font-mono text-base font-bold tracking-widest">
                    {submittedResult.demoOtpCode}
                  </code>
                </div>
              ) : null}
            </div>

            <form onSubmit={handleConfirmOtpNow} className="space-y-4">
              <div>
                <label
                  htmlFor="post-pur-otp"
                  className="block text-xs font-semibold text-brand-text mb-1.5"
                >
                  Enter {supplierCategory} 6-Digit OTP to Confirm Purchase
                </label>
                <input
                  id="post-pur-otp"
                  type="text"
                  maxLength={6}
                  required
                  value={enteredOtp}
                  onChange={(e) => setEnteredOtp(e.target.value)}
                  placeholder="Enter 6-digit OTP"
                  className="w-full px-4 py-2.5 text-center font-mono text-lg font-bold tracking-widest bg-brand-surface border border-brand-border rounded-xl focus:outline-none focus:ring-2 focus:ring-brand-primary/30 focus:border-brand-primary"
                />
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 pt-2">
                <button
                  type="button"
                  onClick={async () => {
                    const newCode = await resendTransactionOtp(
                      submittedResult.otpId || submittedResult.purchase?.id
                    );
                    if (typeof newCode === 'string' && newCode.trim()) {
                      setSubmittedResult((prev) => ({ ...prev, demoOtpCode: newCode }));
                    }
                  }}
                  className="px-3 py-2 rounded-lg text-xs font-semibold bg-brand-light text-brand-primary hover:bg-brand-secondary hover:text-white transition-colors cursor-pointer"
                >
                  Resend OTP
                </button>

                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      const createdPurchase = submittedResult.purchase;
                      setSubmittedResult(null);
                      if (onSuccess) {
                        onSuccess(createdPurchase);
                      } else if (createdPurchase?.id) {
                        navigate(`${directoryPath}?purchaseId=${createdPurchase.id}`);
                      }
                    }}
                    className="px-3.5 py-2 rounded-lg text-xs font-semibold bg-brand-background border border-brand-border text-brand-text hover:bg-brand-light transition-colors cursor-pointer"
                  >
                    Verify Later (Keep Pending)
                  </button>
                  <button
                    type="submit"
                    className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg text-xs font-semibold bg-brand-primary text-white hover:bg-brand-secondary transition-colors cursor-pointer"
                  >
                    <CheckCircle2 className="w-4 h-4" />
                    Verify &amp; Confirm Purchase
                  </button>
                </div>
              </div>
            </form>
          </div>
        )}
      </VendorModal>
    </>
  );
}

export default PurchaseForm;

