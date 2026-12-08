import { useState } from 'react';
import { Outlet } from 'react-router-dom';
import { Loader2 } from 'lucide-react';
import { useVendor } from '../../hooks/useVendor';
import VendorSidebar from './VendorSidebar';
import VendorNavbar from './VendorNavbar';
import VendorErrorBoundary from './VendorErrorBoundary';

export function VendorLayout() {
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(false);
  const [isMobileSidebarOpen, setIsMobileSidebarOpen] = useState(false);
  const { isVendorDataLoading } = useVendor();

  return (
    <div className="min-h-screen w-full bg-[#F5FAF8] text-brand-text flex [&_svg]:!max-w-none [&_svg]:shrink-0 [&_.text-\[10px\]]:!text-[10px] [&_.text-\[11px\]]:!text-[11px] [&_.text-xs]:!text-xs [&_.text-sm]:!text-sm [&_.text-base]:!text-base [&_.text-lg]:!text-lg [&_.text-xl]:!text-xl [&_.sm\:text-sm]:sm:!text-sm [&_.font-normal]:!font-normal [&_.font-medium]:!font-medium [&_.font-semibold]:!font-semibold [&_.font-bold]:!font-bold [&_.font-extrabold]:!font-extrabold">
      <VendorSidebar
        isCollapsed={isSidebarCollapsed}
        onToggleCollapse={() => setIsSidebarCollapsed((prev) => !prev)}
        isMobileOpen={isMobileSidebarOpen}
        onCloseMobile={() => setIsMobileSidebarOpen(false)}
      />

      <div
        className={`flex-1 flex flex-col min-w-0 transition-all duration-300 ${
          isSidebarCollapsed ? 'lg:pl-20' : 'lg:pl-64'
        }`}
      >
        <VendorNavbar
          onOpenMobileSidebar={() => setIsMobileSidebarOpen(true)}
          onToggleDesktopSidebar={() => setIsSidebarCollapsed((prev) => !prev)}
        />

        <main className="flex-1 w-full min-w-0 px-4 py-4 sm:px-6 sm:py-5">
          {isVendorDataLoading && (
            <div className="mb-3 px-3.5 py-2 rounded-xl bg-[#CCFBF1]/60 border border-[#14B8A6]/30 text-[#0F766E] text-xs font-semibold flex items-center gap-2">
              <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
              <span>Loading vendor workspace data...</span>
            </div>
          )}
          <VendorErrorBoundary fallbackTitle="Unable to load this Vendor page">
            <Outlet />
          </VendorErrorBoundary>
        </main>

        <footer className="px-4 sm:px-6 py-2.5 border-t border-brand-border bg-brand-surface text-xs text-brand-muted flex flex-col sm:flex-row items-center justify-between gap-2">
          <span>
            Agri Raw Product Purchase & Billing Management ERP • Vendor Portal v2.4
          </span>
          <span>
            Kurnool Integrated Hub • Traceable Procurement, Milling & Billing System
          </span>
        </footer>
      </div>
    </div>
  );
}

export default VendorLayout;

