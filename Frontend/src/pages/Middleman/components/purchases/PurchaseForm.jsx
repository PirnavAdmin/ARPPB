import React, { useState, useMemo, useEffect } from 'react';
import { Calendar, MapPin, Send, Save, Loader2 } from 'lucide-react';
import { FarmerSelector } from './FarmerSelector';
import { PurchaseProductDetails } from './PurchaseProductDetails';
import { PurchaseSummary } from './PurchaseSummary';
import { FormField } from '../common/FormField';
import { calculatePurchaseTotals } from '../../../../utils/middleman/calculations';
import { validatePurchaseForm } from '../../../../utils/middleman/validation';
import { formatINR } from '../../../../utils/middleman/formatters';

const getTodayIso = () => new Date().toISOString().slice(0, 10);
const getDefaultDueIso = () => new Date(Date.now() + 14 * 24 * 3600 * 1000).toISOString().slice(0, 10);

export const PurchaseForm = ({
  farmers = [],
  initialDraft = null,
  onSubmit,
  onSaveDraft,
}) => {
  const buildFormState = (draft = null) => {
    const today = getTodayIso();
    const defaultDueDate = getDefaultDueIso();
    if (draft) {
      return {
        farmerId: draft.farmerId || '',
        cropName: draft.cropName || '',
        variety: draft.variety || '',
        quality: draft.quality || draft.qualityGrade || 'Grade A',
        quantity: draft.quantity ? String(draft.quantity) : '',
        unit: draft.unit || 'Quintal',
        rate: draft.rate ? String(draft.rate) : '',
        purchaseDate: draft.purchaseDate ? String(draft.purchaseDate).slice(0, 10) : today,
        expectedPaymentDate: draft.expectedPaymentDate ? String(draft.expectedPaymentDate).slice(0, 10) : defaultDueDate,
        pickupLocation: draft.pickupLocation || '',
        deliveryDate: draft.deliveryDate ? String(draft.deliveryDate).slice(0, 10) : today,
        notes: draft.notes || '',
      };
    }
    return {
      farmerId: '',
      cropName: '',
      variety: '',
      quality: 'Grade A',
      quantity: '',
      unit: 'Quintal',
      rate: '',
      purchaseDate: today,
      expectedPaymentDate: defaultDueDate,
      pickupLocation: '',
      deliveryDate: today,
      notes: '',
    };
  };

  const buildInitialFarmerPayment = (draft = null) => {
    const today = getTodayIso();
    const fp = draft?.farmerPayment;
    return {
      paymentStatus:
        fp?.paymentStatus && String(fp.paymentStatus).toLowerCase() === 'paid'
          ? 'Paid'
          : 'Pending',
      paymentDate: fp?.paymentDate
        ? String(fp.paymentDate).slice(0, 10)
        : draft?.expectedPaymentDate
        ? String(draft.expectedPaymentDate).slice(0, 10)
        : today,
      paymentMode: fp?.paymentMode || 'Bank Transfer (NEFT/RTGS)',
    };
  };

  const [formData, setFormData] = useState(() => buildFormState(initialDraft));
  const [farmerPayment, setFarmerPayment] = useState(() => buildInitialFarmerPayment(initialDraft));

  useEffect(() => {
    if (initialDraft) {
      setFormData(buildFormState(initialDraft));
      setFarmerPayment(buildInitialFarmerPayment(initialDraft));
      setErrors({});
    }
  }, [initialDraft]);

  const [errors, setErrors] = useState({});
  const [submittingMode, setSubmittingMode] = useState(null);

  const selectedFarmer = useMemo(
    () => farmers.find((f) => f.farmerId === formData.farmerId),
    [farmers, formData.farmerId]
  );

  const handleChange = (e) => {
    const { name, value } = e.target;
    setFormData((prev) => {
      const next = { ...prev, [name]: value };
      if (name === 'cropName' && selectedFarmer) {
        const regMatch = (selectedFarmer.registeredCrops || []).find(
          (c) => String(c.cropName || '').trim().toLowerCase() === String(value || '').trim().toLowerCase()
        );
        if (regMatch) {
          next.variety = regMatch.cropVariety || '';
          if (regMatch.qualityGrade) next.quality = regMatch.qualityGrade;
          if (regMatch.expectedPrice > 0 && !prev.rate) next.rate = String(regMatch.expectedPrice);
        } else {
          next.variety = '';
        }
      }
      return next;
    });
    if (errors[name]) setErrors((prev) => ({ ...prev, [name]: null }));
  };

  const handleFarmerSelect = (farmerId) => {
    const farmer = farmers.find((f) => f.farmerId === farmerId);
    const regCrops = Array.isArray(farmer?.registeredCrops) ? farmer.registeredCrops : [];
    const fallbackCrops = Array.isArray(farmer?.crops) ? farmer.crops : [];
    const singleCrop = regCrops.length === 1 ? regCrops[0] : null;
    const autoCropName = singleCrop?.cropName || (regCrops.length === 0 && fallbackCrops.length === 1 ? fallbackCrops[0] : '');

    setFormData((prev) => ({
      ...prev,
      farmerId,
      cropName: autoCropName,
      variety: singleCrop?.cropVariety || '',
      pickupLocation: farmer ? `${farmer.village}, ${farmer.district}` : '',
    }));
    setErrors((prev) => ({ ...prev, farmerId: null, cropName: null }));
  };

  // Live Calculations
  const totals = useMemo(() => {
    return calculatePurchaseTotals({
      quantity: formData.quantity,
      rate: formData.rate,
    });
  }, [formData.quantity, formData.rate]);

  const handleSubmit = async (e, isDraft = false) => {
    e?.preventDefault();
    if (submittingMode) return;

    if (!isDraft) {
      const { isValid, errors: validationErrors } = validatePurchaseForm(formData);
      if (!isValid) {
        setErrors(validationErrors);
        return;
      }
    }

    const payload = {
      ...formData,
      farmerName: selectedFarmer ? selectedFarmer.name : 'Unknown Farmer',
      farmerMobile: selectedFarmer ? selectedFarmer.mobile : '',
      farmerLocation: selectedFarmer ? `${selectedFarmer.village}, ${selectedFarmer.district}` : '',
      quantity: Number(formData.quantity) || 0,
      rate: Number(formData.rate) || 0,
      subtotal: totals.subtotal,
      farmerPayableAmount: totals.farmerPayable,
      transportation: 0,
      loading: 0,
      otherCharges: 0,
      additionalCharges: 0,
      totalAmount: totals.subtotal,
      averageCostPerUnit: totals.averageCostPerUnit,
      farmerPayment: {
        paymentStatus: farmerPayment.paymentStatus,
        paymentDate: farmerPayment.paymentDate || null,
        paymentMode: farmerPayment.paymentMode,
      },
      logisticsAllocations: null,
    };

    setSubmittingMode(isDraft ? 'draft' : 'submit');
    try {
      if (isDraft) {
        await onSaveDraft(payload);
      } else {
        await onSubmit(payload);
      }
    } finally {
      setSubmittingMode(null);
    }
  };

  return (
    <form onSubmit={(e) => handleSubmit(e, false)} className="space-y-6">
      {/* 1. Farmer Details Section */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <h3 className="text-sm font-bold uppercase tracking-wider text-[#0F766E] border-b border-[#E2E8F0] pb-2">
          1. Farmer Identification
        </h3>
        <FarmerSelector
          farmers={farmers}
          selectedFarmerId={formData.farmerId}
          onSelectFarmer={handleFarmerSelect}
          error={errors.farmerId}
        />
      </div>

      {/* 2. Product Details Section */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <h3 className="text-sm font-bold uppercase tracking-wider text-[#0F766E] border-b border-[#E2E8F0] pb-2">
          2. Raw Produce &amp; Pricing
        </h3>
        <PurchaseProductDetails
          formData={formData}
          onChange={handleChange}
          selectedFarmer={selectedFarmer}
          subtotal={totals.subtotal}
          errors={errors}
        />
      </div>

      {/* 3. Transaction Timeline & Pickup Location */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <h3 className="text-sm font-bold uppercase tracking-wider text-[#0F766E] border-b border-[#E2E8F0] pb-2">
          3. Transaction Timeline &amp; Delivery Details
        </h3>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3.5">
          <FormField label="Purchase Date" name="purchaseDate" required error={errors.purchaseDate}>
            <div className="relative">
              <Calendar className="w-4 h-4 text-[#64748B] absolute left-3 top-3 pointer-events-none" />
              <input
                type="date"
                name="purchaseDate"
                value={formData.purchaseDate}
                onChange={handleChange}
                className="w-full pl-9 pr-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none cursor-pointer"
              />
            </div>
          </FormField>

          <FormField label="Expected Payment Date" name="expectedPaymentDate" required error={errors.expectedPaymentDate}>
            <div className="relative">
              <Calendar className="w-4 h-4 text-[#64748B] absolute left-3 top-3 pointer-events-none" />
              <input
                type="date"
                name="expectedPaymentDate"
                value={formData.expectedPaymentDate}
                onChange={handleChange}
                className="w-full pl-9 pr-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none cursor-pointer font-medium"
              />
            </div>
          </FormField>

          <FormField label="Pickup Location" name="pickupLocation">
            <div className="relative">
              <MapPin className="w-4 h-4 text-[#64748B] absolute left-3 top-3 pointer-events-none" />
              <input
                type="text"
                name="pickupLocation"
                value={formData.pickupLocation}
                onChange={handleChange}
                placeholder="Farm gate / Yard"
                className="w-full pl-9 pr-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none"
              />
            </div>
          </FormField>

          <FormField label="Delivery Date" name="deliveryDate">
            <input
              type="date"
              name="deliveryDate"
              value={formData.deliveryDate}
              onChange={handleChange}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none cursor-pointer"
            />
          </FormField>
        </div>

        <FormField label="Purchase Transaction Notes" name="notes">
          <textarea
            name="notes"
            rows={2}
            value={formData.notes}
            onChange={handleChange}
            placeholder="Moisture level, bag count, weighing slip reference..."
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none"
          />
        </FormField>
      </div>

      {/* 4. Farmer Payment Details */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[#E2E8F0] pb-2">
          <h3 className="text-sm font-bold uppercase tracking-wider text-[#0F766E]">
            4. Farmer Payment Details
          </h3>
          <span className="text-[11px] text-[#64748B]">
            Payable strictly equals agricultural produce subtotal
          </span>
        </div>

        <div className="p-4 rounded-xl border border-emerald-200/80 bg-emerald-50/30 space-y-3">
          <div className="flex items-center justify-between border-b border-emerald-200/60 pb-2">
            <span className="text-xs font-bold uppercase tracking-wider text-emerald-800">
              Farmer Payment
            </span>
            <span className="text-xs font-black text-emerald-700">
              {formatINR(totals.farmerPayable)}
            </span>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 lg:grid-cols-6 gap-3 text-xs">
            <div>
              <span className="text-[11px] text-[#64748B] block">Farmer Name</span>
              <span className="font-semibold text-[#1F2937]">
                {selectedFarmer ? selectedFarmer.name : 'Select a farmer above'}
              </span>
            </div>
            <div>
              <span className="text-[11px] text-[#64748B] block">Purchase Transaction ID</span>
              <span className="font-mono font-semibold text-[#0F766E]">
                {initialDraft?.purchaseId || 'Auto-assigned on submit'}
              </span>
            </div>
            <div>
              <span className="text-[11px] text-[#64748B] block">Product Amount</span>
              <span className="font-bold text-[#1F2937]">{formatINR(totals.farmerPayable)}</span>
            </div>
            <FormField label="Payment Status" name="farmerPaymentStatus">
              <select
                value={farmerPayment.paymentStatus}
                onChange={(e) =>
                  setFarmerPayment((prev) => ({ ...prev, paymentStatus: e.target.value }))
                }
                className="w-full px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white font-medium"
              >
                <option value="Pending">Pending (Payable Due)</option>
                <option value="Paid">Paid</option>
              </select>
            </FormField>

            <FormField label="Payment Date" name="farmerPaymentDate">
              <input
                type="date"
                value={farmerPayment.paymentDate}
                onChange={(e) =>
                  setFarmerPayment((prev) => ({ ...prev, paymentDate: e.target.value }))
                }
                className="w-full px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white"
              />
            </FormField>

            <FormField label="Payment Mode" name="farmerPaymentMode">
              <select
                value={farmerPayment.paymentMode}
                onChange={(e) =>
                  setFarmerPayment((prev) => ({ ...prev, paymentMode: e.target.value }))
                }
                className="w-full px-2.5 py-1.5 text-xs rounded-lg border border-[#E2E8F0] bg-white font-medium"
              >
                <option value="Bank Transfer (NEFT/RTGS)">Bank Transfer (NEFT/RTGS)</option>
                <option value="UPI">UPI</option>
                <option value="Cash">Cash</option>
                <option value="Cheque">Cheque</option>
              </select>
            </FormField>
          </div>
        </div>
      </div>

      {/* 5. Live Calculation Summary */}
      <PurchaseSummary
        subtotal={totals.subtotal}
        rate={formData.rate}
        unit={formData.unit}
      />

      {/* 6. Form Submission Buttons */}
      <div className="flex flex-col sm:flex-row items-center justify-end gap-3 pt-2">
        <button
          type="button"
          disabled={Boolean(submittingMode)}
          onClick={(e) => handleSubmit(e, true)}
          className="w-full sm:w-auto inline-flex items-center justify-center gap-1.5 px-5 py-2.5 rounded-xl text-xs sm:text-sm font-semibold border border-[#E2E8F0] bg-white hover:bg-slate-50 disabled:opacity-60 disabled:cursor-not-allowed text-[#1F2937] shadow-xs cursor-pointer transition-all"
        >
          {submittingMode === 'draft' ? (
            <Loader2 className="w-4 h-4 animate-spin text-[#64748B]" />
          ) : (
            <Save className="w-4 h-4 text-[#64748B]" />
          )}
          <span>{submittingMode === 'draft' ? 'Saving Draft...' : (initialDraft ? 'Update Draft' : 'Save as Draft')}</span>
        </button>

        <button
          type="submit"
          disabled={Boolean(submittingMode)}
          className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-6 py-2.5 rounded-xl text-xs sm:text-sm font-bold bg-[#0F766E] hover:bg-[#115E59] disabled:opacity-60 disabled:cursor-not-allowed text-white shadow-md shadow-[#0F766E]/20 cursor-pointer transition-all"
        >
          {submittingMode === 'submit' ? (
            <Loader2 className="w-4 h-4 animate-spin text-[#CCFBF1]" />
          ) : (
            <Send className="w-4 h-4 text-[#CCFBF1]" />
          )}
          <span>{submittingMode === 'submit' ? 'Submitting Purchase...' : (initialDraft ? 'Finalize & Request OTP' : 'Submit Purchase & Request OTP')}</span>
        </button>
      </div>
    </form>
  );
};

export default PurchaseForm;
