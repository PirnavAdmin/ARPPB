import React, { useState } from 'react';
import { Star } from 'lucide-react';

export const RATING_LABELS = {
  1: 'Very Poor',
  2: 'Poor',
  3: 'Average',
  4: 'Very Good',
  5: 'Excellent',
};

export function StarRating({
  value = 0,
  onChange,
  size = 24,
  readOnly = false,
  showLabel = false,
  ariaLabel = 'Rating',
}) {
  const [hover, setHover] = useState(0);
  const display = hover || value;

  return (
    <div className="inline-flex items-center gap-2">
      <div
        className="inline-flex items-center gap-1"
        role={readOnly ? 'img' : 'radiogroup'}
        aria-label={`${ariaLabel}: ${value} out of 5 stars`}
        onMouseLeave={() => !readOnly && setHover(0)}
      >
        {[1, 2, 3, 4, 5].map((star) => {
          const filled = star <= display;
          if (readOnly) {
            return (
              <Star
                key={star}
                size={size}
                className={filled ? 'fill-[#FFAD00] text-[#FFAD00]' : 'fill-[#D1D5DB] text-[#D1D5DB]'}
              />
            );
          }
          return (
            <button
              key={star}
              type="button"
              role="radio"
              aria-checked={value === star}
              aria-label={`${star} star${star > 1 ? 's' : ''}`}
              onMouseEnter={() => setHover(star)}
              onClick={() => onChange?.(star)}
              className="transition-transform duration-150 hover:scale-110 focus:outline-none cursor-pointer"
            >
              <Star
                size={size}
                className={filled ? 'fill-[#FFAD00] text-[#FFAD00]' : 'fill-[#D1D5DB] text-[#D1D5DB]'}
              />
            </button>
          );
        })}
      </div>
      {showLabel && display > 0 && (
        <span className="text-xs font-bold text-[#00552D]">{RATING_LABELS[display]}</span>
      )}
    </div>
  );
}

export default StarRating;
