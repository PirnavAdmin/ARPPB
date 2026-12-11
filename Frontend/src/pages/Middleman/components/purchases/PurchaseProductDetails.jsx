import React from 'react';
import { FormField } from '../common/FormField';
import {
  CROP_LIST,
  CROP_VARIETIES,
  QUALITY_GRADES,
  STANDARD_UNITS,
} from '../../../../utils/middleman/transactionHelpers';
import { formatINR } from '../../../../utils/middleman/formatters';

export const PurchaseProductDetails = ({
  formData,
  onChange,
  selectedFarmer = null,
  subtotal = 0,
  errors = {},
}) => {
  const registeredCrops = Array.isArray(selectedFarmer?.registeredCrops)
    ? selectedFarmer.registeredCrops
    : [];

  const eligibleCropNames = React.useMemo(() => {
    if (!selectedFarmer) return [];
    const fromDetails = registeredCrops.map((c) => String(c.cropName || '').trim()).filter(Boolean);
    const fromStrings = Array.isArray(selectedFarmer.crops)
      ? selectedFarmer.crops.map((c) => String(c || '').trim()).filter(Boolean)
      : [];
    const combined = fromDetails.length > 0 ? fromDetails : fromStrings;
    const seen = new Set();
    return combined.filter((name) => {
      const key = name.toLowerCase();
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  }, [selectedFarmer, registeredCrops]);

  const registeredVarietiesForCrop = React.useMemo(() => {
    if (!formData.cropName) return [];
    const fromFarmer = registeredCrops
      .filter((c) => String(c.cropName || '').trim().toLowerCase() === String(formData.cropName).trim().toLowerCase())
      .map((c) => String(c.cropVariety || '').trim())
      .filter(Boolean);
    const fallback = CROP_VARIETIES[formData.cropName] || [];
    return [...new Set([...fromFarmer, ...fallback])];
  }, [formData.cropName, registeredCrops]);

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-3.5">
        {/* Crop Name — strictly filtered to selected farmer's registered crops */}
        <FormField label="Crop Name" name="cropName" required error={errors.cropName}>
          <select
            name="cropName"
            value={formData.cropName}
            disabled={!selectedFarmer || eligibleCropNames.length === 0}
            onChange={onChange}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium cursor-pointer disabled:bg-slate-50 disabled:text-slate-500 disabled:cursor-not-allowed"
          >
            <option value="">
              {!selectedFarmer
                ? 'Select a farmer first'
                : eligibleCropNames.length === 0
                ? 'No registered crops for this farmer'
                : 'Select Registered Crop'}
            </option>
            {eligibleCropNames.map((crop) => (
              <option key={crop} value={crop}>
                {crop}
              </option>
            ))}
          </select>
        </FormField>

        {/* Variety */}
        <FormField label="Crop Variety" name="variety">
          <input
            type="text"
            name="variety"
            list="variety-list"
            value={formData.variety}
            onChange={onChange}
            placeholder="Select or enter variety"
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none"
          />
          <datalist id="variety-list">
            {registeredVarietiesForCrop.map((v) => (
              <option key={v} value={v} />
            ))}
          </datalist>
        </FormField>

        {/* Quality Grade */}
        <FormField label="Quality Grade" name="quality">
          <select
            name="quality"
            value={formData.quality}
            onChange={onChange}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium cursor-pointer"
          >
            {QUALITY_GRADES.map((grade) => (
              <option key={grade} value={grade}>
                {grade}
              </option>
            ))}
          </select>
        </FormField>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-4 gap-3.5 items-end">
        {/* Purchased Quantity — manually entered by buyer (no farmer stock cap) */}
        <FormField label="Purchased Quantity" name="quantity" required error={errors.quantity}>
          <input
            type="number"
            name="quantity"
            min="0.01"
            step="any"
            value={formData.quantity}
            onChange={onChange}
            placeholder="Enter quantity"
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-bold"
          />
        </FormField>

        {/* Unit */}
        <FormField label="Unit of Measure" name="unit">
          <select
            name="unit"
            value={formData.unit}
            onChange={onChange}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium cursor-pointer"
          >
            {STANDARD_UNITS.map((u) => (
              <option key={u} value={u}>
                {u}
              </option>
            ))}
          </select>
        </FormField>

        {/* Price per Unit */}
        <FormField label={`Price per ${formData.unit || 'Unit'} (₹)`} name="rate" required error={errors.rate}>
          <input
            type="number"
            name="rate"
            min="1"
            step="any"
            value={formData.rate}
            onChange={onChange}
            placeholder="Rate in ₹"
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-bold"
          />
        </FormField>

        {/* Dynamic Subtotal Display */}
        <div className="p-2.5 rounded-xl bg-slate-50 border border-[#E2E8F0] flex flex-col justify-center h-[42px]">
          <span className="text-[10px] text-[#64748B] font-semibold uppercase">Product Subtotal</span>
          <span className="text-sm font-extrabold text-[#0F766E] truncate">
            {formatINR(subtotal)}
          </span>
        </div>
      </div>
    </div>
  );
};

export default PurchaseProductDetails;

