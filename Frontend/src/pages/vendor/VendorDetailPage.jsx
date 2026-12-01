import { ArrowLeft } from 'lucide-react';
import VendorPageHeader from './VendorPageHeader';
import VendorErrorBoundary from './VendorErrorBoundary';

/**
 * Full-page detail view shell used by the Partners & Directory screens
 * (Farmers, Middlemen, Customers) when a record is opened via the Eye icon.
 * Renders inside the existing Vendor layout (sidebar + navbar remain visible).
 */
export function VendorDetailPage({
  title,
  subtitle = '',
  icon = null,
  backLabel = 'Back',
  onBack,
  children,
}) {
  return (
    <div className="space-y-4">
      <button
        type="button"
        onClick={onBack}
        className="group inline-flex items-center gap-2 h-9 px-3.5 rounded-xl text-xs font-semibold bg-white border border-brand-border text-brand-primary hover:bg-brand-light hover:border-brand-secondary shadow-2xs transition-colors duration-200 cursor-pointer"
      >
        <ArrowLeft className="w-4 h-4 stroke-[2.2] transition-transform duration-200 group-hover:-translate-x-0.5" />
        <span>{backLabel}</span>
      </button>

      <VendorPageHeader title={title} subtitle={subtitle} icon={icon} showBreadcrumb={false} />

      <div className="bg-white rounded-2xl border border-brand-border shadow-xs p-4 sm:p-6">
        <VendorErrorBoundary fallbackTitle="Unable to display profile details" onReset={onBack} resetLabel={backLabel}>
          {children}
        </VendorErrorBoundary>
      </div>
    </div>
  );
}

export default VendorDetailPage;

