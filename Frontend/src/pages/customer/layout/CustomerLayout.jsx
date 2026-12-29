import { Suspense, useState } from 'react';
import { Outlet } from 'react-router-dom';
import CustomerSidebar from './CustomerSidebar';
import CustomerNavbar from './CustomerNavbar';

function CustomerPageLoading() {
  return (
    <div className="mx-auto w-full max-w-7xl space-y-5 py-1" role="status" aria-label="Loading Customer Portal page">
      <span className="sr-only">Loading Customer Portal page...</span>
      <div className="h-8 w-56 animate-pulse rounded-lg bg-[#E2E8F0]" />
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {[0, 1, 2, 3].map((item) => (
          <div key={item} className="h-28 animate-pulse rounded-xl border border-[#E2E8F0] bg-white" />
        ))}
      </div>
      <div className="h-72 animate-pulse rounded-xl border border-[#E2E8F0] bg-white" />
    </div>
  );
}

export function CustomerLayout() {
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(false);
  const [isMobileSidebarOpen, setIsMobileSidebarOpen] = useState(false);

  return (
    <div className="min-h-screen w-full bg-[#F5FAF8] text-[#0F172A] flex">
      <CustomerSidebar
        isCollapsed={isSidebarCollapsed}
        onToggleCollapse={() => setIsSidebarCollapsed((prev) => !prev)}
        isMobileOpen={isMobileSidebarOpen}
        onCloseMobile={() => setIsMobileSidebarOpen(false)}
      />

      <div
        className={`flex-1 flex flex-col min-w-0 transition-all duration-300 ${isSidebarCollapsed ? 'lg:pl-16' : 'lg:pl-56'
          }`}
      >
        <CustomerNavbar
          onOpenMobileSidebar={() => setIsMobileSidebarOpen(true)}
          onToggleDesktopSidebar={() => setIsSidebarCollapsed((prev) => !prev)}
        />

        <main className="flex-1 w-full min-w-0 px-4 py-4 sm:px-6 sm:py-5">
          <Suspense fallback={<CustomerPageLoading />}>
            <Outlet />
          </Suspense>
        </main>

        <footer className="px-4 sm:px-5 py-2.5 border-t border-[#E2E8F0] bg-white text-[11px] text-[#64748B] flex flex-col sm:flex-row items-center justify-between gap-2">
          <span>
            AgriConnect ERP &bull; Customer Portal
          </span>
          <span>
            Raw Agricultural Sourcing &bull; Traceable OTP Verification
          </span>
        </footer>
      </div>
    </div>
  );
}

export default CustomerLayout;

