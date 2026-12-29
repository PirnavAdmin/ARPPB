import { useState, useEffect } from 'react';
import { Minus, Plus } from 'lucide-react';
import {
  fromNativeQuantity,
  getKgFactor,
  isWeightUnit,
  toNativeQuantity,
} from '../utils/quantityCalculator';

export function QuantityInput({ product, nativeQuantity, onChange }) {
  const productUnit = product?.unit || 'Kg';
  const weightBased = isWeightUnit(productUnit);
  const [inputUnit, setInputUnit] = useState(() => {
    if (!weightBased) return productUnit;
    const factor = getKgFactor(productUnit);
    const kg = (Number(nativeQuantity) || 0) * (factor || 1);
    return kg > 0 && kg < 1 ? 'g' : productUnit;
  });

  const [textValue, setTextValue] = useState(() => {
    const val = fromNativeQuantity(nativeQuantity, productUnit, inputUnit);
    return String(Number(val.toFixed(4)));
  });

  useEffect(() => {
    const val = fromNativeQuantity(nativeQuantity, productUnit, inputUnit);
    setTextValue(String(Number(val.toFixed(4))));
  }, [nativeQuantity, productUnit, inputUnit]);

  const handleUnitSwitch = (nextUnit) => {
    setInputUnit(nextUnit);
    const converted = fromNativeQuantity(nativeQuantity, productUnit, nextUnit);
    setTextValue(String(Number(converted.toFixed(4))));
  };

  const handleTextChange = (raw) => {
    setTextValue(raw);
    if (raw === '' || raw === '.') return;
    const parsed = Number(raw);
    if (Number.isFinite(parsed)) {
      const nextNative = toNativeQuantity(parsed, inputUnit, productUnit);
      onChange(nextNative);
    }
  };

  const stepAmount = () => {
    if (!weightBased) return 1;
    if (inputUnit === 'g') return 50;
    const factor = getKgFactor(inputUnit);
    if (factor === 100) return 0.1; // Quintal -> 10kg step
    return 0.25; // Kg -> 250g step
  };

  const handleAdjust = (deltaSign) => {
    const step = stepAmount() * deltaSign;
    const currentDisplay = fromNativeQuantity(nativeQuantity, productUnit, inputUnit);
    const nextDisplay = Math.max(0, Number((currentDisplay + step).toFixed(4)));
    const nextNative = toNativeQuantity(nextDisplay, inputUnit, productUnit);
    onChange(nextNative);
  };

  return (
    <div className="space-y-1.5">
      <div className="flex items-center gap-1.5 flex-wrap">
        <button
          type="button"
          onClick={() => handleAdjust(-1)}
          aria-label="Decrease quantity"
          className="w-7 h-7 rounded-lg border border-[#E2E8F0] bg-white hover:bg-[#F5FAF8] flex items-center justify-center text-[#1F2937] cursor-pointer"
        >
          <Minus className="w-3 h-3" />
        </button>

        <input
          type="number"
          step="any"
          min="0"
          value={textValue}
          onChange={(e) => handleTextChange(e.target.value)}
          aria-label={`Quantity for ${product.name}`}
          className="w-20 px-2 py-1 text-xs font-semibold text-center bg-white border border-[#E2E8F0] rounded-lg focus:outline-none focus:border-[#0F766E]"
        />

        <button
          type="button"
          onClick={() => handleAdjust(1)}
          aria-label="Increase quantity"
          className="w-7 h-7 rounded-lg border border-[#E2E8F0] bg-white hover:bg-[#F5FAF8] flex items-center justify-center text-[#1F2937] cursor-pointer"
        >
          <Plus className="w-3 h-3" />
        </button>

        {weightBased ? (
          <select
            value={inputUnit}
            onChange={(e) => handleUnitSwitch(e.target.value)}
            aria-label="Weight unit"
            className="px-2 py-1 text-[11px] font-semibold bg-[#F5FAF8] border border-[#CCFBF1] rounded-lg text-[#0F766E] cursor-pointer"
          >
            <option value="g">g</option>
            <option value="Kg">Kg</option>
            {productUnit !== 'Kg' && productUnit !== 'g' && (
              <option value={productUnit}>{productUnit}</option>
            )}
          </select>
        ) : (
          <span className="text-[11px] font-semibold text-[#64748B]">{productUnit}</span>
        )}
      </div>

      {weightBased && (
        <div className="flex items-center gap-1 flex-wrap">
          {[
            { label: '50g', g: 50 },
            { label: '100g', g: 100 },
            { label: '250g', g: 250 },
            { label: '500g', g: 500 },
            { label: '1kg', g: 1000 },
          ].map((preset) => (
            <button
              key={preset.label}
              type="button"
              onClick={() => onChange(toNativeQuantity(preset.g, 'g', productUnit))}
              className="px-1.5 py-0.5 rounded text-[10px] font-semibold bg-[#F5FAF8] text-[#0F766E] border border-[#CCFBF1] hover:bg-[#CCFBF1] cursor-pointer"
            >
              {preset.label}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
