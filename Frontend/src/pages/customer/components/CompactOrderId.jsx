import { useState } from 'react';
import { Copy, Check } from 'lucide-react';

export function formatCompactId(value, prefixLen = 7, suffixLen = 4) {
  const str = String(value || '').trim();
  if (!str) return '—';
  if (str.length <= prefixLen + suffixLen + 3) return str;
  return `${str.slice(0, prefixLen)}...${str.slice(-suffixLen)}`;
}

export function CompactOrderId({ value, className = '', showCopy = true, truncate = true }) {
  const [copied, setCopied] = useState(false);
  const fullId = String(value || '').trim();
  if (!fullId) return null;

  const displayId = truncate ? formatCompactId(fullId) : fullId;

  const handleCopy = async (e) => {
    e.stopPropagation();
    try {
      await navigator.clipboard.writeText(fullId);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {
      // Clipboard unavailable
    }
  };

  return (
    <span className={`inline-flex items-center gap-1.5 max-w-full min-w-0 ${truncate ? '' : 'whitespace-nowrap'} ${className}`}>
      <span className={truncate ? 'truncate' : 'whitespace-nowrap'} title={fullId}>
        {displayId}
      </span>
      {showCopy && (
        <button
          type="button"
          onClick={handleCopy}
          title={`Copy ${fullId}`}
          aria-label={`Copy ${fullId}`}
          className="text-[#64748B] hover:text-[#0F766E] shrink-0 cursor-pointer p-0.5 rounded"
        >
          {copied ? (
            <Check className="w-3 h-3 text-emerald-600" />
          ) : (
            <Copy className="w-3 h-3" />
          )}
        </button>
      )}
    </span>
  );
}

export default CompactOrderId;

