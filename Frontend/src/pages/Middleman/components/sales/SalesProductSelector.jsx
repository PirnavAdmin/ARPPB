import React, { useMemo } from 'react';
import { Boxes } from 'lucide-react';
import { FormField } from '../common/FormField';
import { QUALITY_GRADES } from '../../../../utils/middleman/transactionHelpers';
import { formatINR, formatIndianNumber } from '../../../../utils/middleman/formatters';

export const SalesProductSelector = ({
  formData,
  onChange,
  onProductSelect,
  inventory = [],
  availableStock = 0,
  subtotal = 0,
  errors = {},
}) => {
  const isOverStock = Number(formData.quantity) > availableStock;
  const products = useMemo(() => {
    const grouped = new Map();

    inventory
      .filter((batch) => Number(batch.availableQuantity) > 0)
      .forEach((batch) => {
        const cropName = String(batch.cropName || '').trim();
        const variety = String(batch.variety || batch.cropVariety || 'Standard').trim();
        const unit = String(batch.unit || 'Quintal').trim();
        if (!cropName) return;

        const key = JSON.stringify([cropName, variety, unit]);
        const product = grouped.get(key) || {
          key,
          cropName,
          variety,
          unit,
          availableQuantity: 0,
        };
        product.availableQuantity += Number(batch.availableQuantity) || 0;
        grouped.set(key, product);
      });

    return Array.from(grouped.values()).sort((a, b) =>
      `${a.cropName} ${a.variety}`.localeCompare(`${b.cropName} ${b.variety}`)
    );
  }, [inventory]);
  const selectedProductKey = formData.cropName
    ? JSON.stringify([formData.cropName, formData.variety || 'Standard', formData.unit || 'Quintal'])
    : '';

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-3.5">
        {/* Select products that have an available inventory balance */}
        <FormField label="Select Product" name="cropName" required error={errors.cropName}>
          <select
            value={selectedProductKey}
            onChange={(event) => {
              const product = products.find((item) => item.key === event.target.value);
              if (product) {
                onProductSelect(product);
              } else {
                onProductSelect({ cropName: '', variety: '', unit: 'Quintal', availableQuantity: 0 });
              }
            }}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium cursor-pointer"
          >
            <option value="">
              {products.length ? '-- Choose Available Product --' : 'No purchased stock available'}
            </option>
            {products.map((product) => (
              <option key={product.key} value={product.key}>
                {product.cropName} - {product.variety} ({formatIndianNumber(product.availableQuantity)} {product.unit})
              </option>
            ))}
          </select>
        </FormField>

        {/* Available Stock Indicator */}
        <div className="p-2.5 rounded-xl bg-teal-50/50 border border-teal-100 flex items-center justify-between">
          <div>
            <span className="text-[10px] text-[#0F766E] font-semibold uppercase block">
              Available in Inventory
            </span>
            <span className="text-base font-extrabold text-[#1F2937]">
              {formatIndianNumber(availableStock)} {formData.unit || 'Qtl'}
            </span>
          </div>
          <Boxes className="w-5 h-5 text-[#0F766E]" />
        </div>

        {/* Quality Grade */}
        <FormField label="Quality Grade" name="quality">
          <select
            name="quality"
            value={formData.quality}
            onChange={onChange}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium cursor-pointer"
          >
            {QUALITY_GRADES.map((g) => (
              <option key={g} value={g}>
                {g}
              </option>
            ))}
          </select>
        </FormField>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-4 gap-3.5 items-end">
        {/* Selling Quantity */}
        <FormField
          label={`Selling Quantity (${formData.unit || 'Qtl'})`}
          name="quantity"
          required
          error={
            errors.quantity ||
            (isOverStock
              ? `Insufficient available stock. Only ${formatIndianNumber(availableStock)} ${formData.unit || 'Quintal'} are available.`
              : null)
          }
        >
          <input
            type="number"
            name="quantity"
            min="0.01"
            max={availableStock || undefined}
            step="any"
            value={formData.quantity}
            onChange={onChange}
            placeholder="Quantity to sell"
            className={`w-full px-3 py-2 text-xs sm:text-sm rounded-xl border focus:ring-2 outline-none font-bold ${
              isOverStock
                ? 'border-[#DC2626] focus:border-[#DC2626] focus:ring-[#DC2626]/15 bg-red-50/20'
                : 'border-[#E2E8F0] focus:border-[#0F766E] focus:ring-[#0F766E]/15'
            }`}
          />
        </FormField>

        {/* Unit */}
        <FormField label="Unit" name="unit">
          <select
            name="unit"
            value={formData.unit}
            disabled={!formData.cropName}
            onChange={onChange}
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none bg-white font-medium disabled:bg-slate-50 disabled:text-slate-500 cursor-pointer disabled:cursor-not-allowed"
          >
            <option value={formData.unit}>{formData.unit}</option>
          </select>
        </FormField>

        {/* Selling Price */}
        <FormField label={`Selling Price per ${formData.unit || 'Unit'} (₹)`} name="rate" required error={errors.rate}>
          <input
            type="number"
            name="rate"
            min="1"
            step="any"
            value={formData.rate}
            onChange={onChange}
            placeholder="Price in ₹"
            className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-bold"
          />
        </FormField>

        {/* Live Subtotal */}
        <div className="p-2.5 rounded-xl bg-slate-50 border border-[#E2E8F0] flex flex-col justify-center h-[42px]">
          <span className="text-[10px] text-[#64748B] font-semibold uppercase">Sales Subtotal</span>
          <span className="text-sm font-extrabold text-[#0F766E] truncate">
            {formatINR(subtotal)}
          </span>
        </div>
      </div>
    </div>
  );
};

export default SalesProductSelector;
