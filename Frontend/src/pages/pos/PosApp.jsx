import { useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  LayoutDashboard,
  ShoppingCart,
  Package,
  Receipt,
  Users,
  Boxes,
  CreditCard,
  RotateCcw,
  BarChart3,
  Settings,
  ScanBarcode,
  Camera,
  CameraOff,
  Search,
  Plus,
  Minus,
  Trash2,
  Printer,
  ArrowLeft,
  ShieldAlert,
  Loader2,
  CheckCircle2,
  Copy,
  X,
  Store,
  Sprout,
  LogOut,
  PanelLeftClose,
  PanelLeftOpen,
} from 'lucide-react';
import { toast } from 'sonner';
import { useAuth } from '../../hooks/useAuth';
import { logoutSession } from '../../services/auth/authService';
import { posService } from '../../services/posService';
import { formatCurrency } from '../../utils/formatCurrency';
import PosStoreSetup from './PosStoreSetup';
import PosProductsModule from './PosProductsModule';
import PosDashboardView from './PosDashboardView';
import CameraScannerModal from './CameraScannerModal';
import PosProfileMenu from './PosProfileMenu';
import PosLogoutModal from './PosLogoutModal';

function clearPosScopedStorage() {
  const prefixes = ['arppb_pos', 'pos_'];
  const cleanStore = (storage) => {
    try {
      const keys = [];
      for (let i = 0; i < storage.length; i += 1) {
        const k = storage.key(i);
        if (k && prefixes.some((p) => k.toLowerCase().startsWith(p))) {
          keys.push(k);
        }
      }
      keys.forEach((k) => storage.removeItem(k));
    } catch {
      // Ignore storage errors
    }
  };
  if (typeof window !== 'undefined') {
    cleanStore(window.sessionStorage);
    cleanStore(window.localStorage);
  }
}

async function stopRegisteredPosSignalRConnections() {
  if (typeof window === 'undefined') return;
  const registry = window.__arppbPosSignalRConnections;
  if (!Array.isArray(registry) || registry.length === 0) return;
  const stops = registry.map((conn) => {
    try {
      return typeof conn?.stop === 'function' ? conn.stop() : Promise.resolve();
    } catch {
      return Promise.resolve();
    }
  });
  await Promise.allSettled(stops);
  window.__arppbPosSignalRConnections = [];
}

const NAV_ITEMS = [
  { key: 'dashboard', label: 'Dashboard', icon: LayoutDashboard },
  { key: 'billing', label: 'POS Billing', icon: ShoppingCart },
  { key: 'products', label: 'Products', icon: Package },
  { key: 'orders', label: 'Orders', icon: Receipt },
  { key: 'customers', label: 'Customers', icon: Users },
  { key: 'inventory', label: 'Inventory', icon: Boxes },
  { key: 'payments', label: 'Payments', icon: CreditCard },
  { key: 'returns', label: 'Sales Returns', icon: RotateCcw },
  { key: 'reports', label: 'Reports', icon: BarChart3 },
  { key: 'settings', label: 'Settings', icon: Settings },
];

export default function PosApp() {
  const navigate = useNavigate();
  const { isAuthenticated, currentUser, logout: authLogout, refreshToken } = useAuth();

  const [activeTab, setActiveTab] = useState('billing');
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
  const [logoutModalOpen, setLogoutModalOpen] = useState(false);
  const [loggingOut, setLoggingOut] = useState(false);
  const isLoggingOutRef = useRef(false);

  const [session, setSession] = useState(null);
  const [sessionError, setSessionError] = useState('');
  const [loadingSession, setLoadingSession] = useState(true);
  const [creatingStore, setCreatingStore] = useState(false);
  const [storeSetupError, setStoreSetupError] = useState('');

  const [products, setProducts] = useState([]);
  const [categories, setCategories] = useState([]);
  const [selectedCategory, setSelectedCategory] = useState('');
  const [search, setSearch] = useState('');
  const [loadingProducts, setLoadingProducts] = useState(false);

  const [barcodeInput, setBarcodeInput] = useState('');
  const [recentScanned, setRecentScanned] = useState([]);
  const [cameraOpen, setCameraOpen] = useState(false);
  const videoRef = useRef(null);
  const streamRef = useRef(null);

  const [cart, setCart] = useState([]);
  const [customerName, setCustomerName] = useState('Walk-in Customer');
  const [customerMobile, setCustomerMobile] = useState('');
  const [discountAmount, setDiscountAmount] = useState(0);
  const [taxRate, setTaxRate] = useState(0);

  const [paymentModalOpen, setPaymentModalOpen] = useState(false);
  const [paymentMethod, setPaymentMethod] = useState('Cash');
  const [paymentAmount, setPaymentAmount] = useState('');
  const [receivedAmount, setReceivedAmount] = useState('');
  const [utrRef, setUtrRef] = useState('');
  const [submittingCheckout, setSubmittingCheckout] = useState(false);
  const checkoutKeyRef = useRef(null);

  const [invoiceOrder, setInvoiceOrder] = useState(null);
  const [thermalMode, setThermalMode] = useState(false);

  const [dashboard, setDashboard] = useState(null);
  const [orders, setOrders] = useState([]);
  const [customers, setCustomers] = useState([]);
  const [returnsList, setReturnsList] = useState([]);
  const [newCustomer, setNewCustomer] = useState({ customerName: '', mobile: '', email: '', address: '', gstin: '' });
  const [returnForm, setReturnForm] = useState({ invoiceNumber: '', reason: '', order: null });

  const stopCamera = useCallback(() => {
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
    }
    setCameraOpen(false);
  }, []);

  useEffect(() => () => stopCamera(), [stopCamera]);

  const clearPosMemoryState = useCallback(() => {
    setSession(null);
    setProducts([]);
    setCategories([]);
    setCart([]);
    setRecentScanned([]);
    setCustomerName('Walk-in Customer');
    setCustomerMobile('');
    setDiscountAmount(0);
    setTaxRate(0);
    setUtrRef('');
    setBarcodeInput('');
    setPaymentModalOpen(false);
    setInvoiceOrder(null);
    setDashboard(null);
    setOrders([]);
    setCustomers([]);
    setReturnsList([]);
  }, []);

  // Protect against browser back/forward cache exposing stale POS state after logout
  useEffect(() => {
    const handlePageShow = (event) => {
      if (event.persisted && !isAuthenticated) {
        stopCamera();
        clearPosMemoryState();
        navigate('/login', { replace: true });
      }
    };
    window.addEventListener('pageshow', handlePageShow);
    return () => window.removeEventListener('pageshow', handlePageShow);
  }, [isAuthenticated, stopCamera, clearPosMemoryState, navigate]);

  // React to cross-tab logout or external auth expiration immediately
  useEffect(() => {
    if (!isAuthenticated) {
      stopCamera();
      stopRegisteredPosSignalRConnections().catch(() => {});
      clearPosScopedStorage();
      clearPosMemoryState();
      navigate('/login', { replace: true });
    }
  }, [isAuthenticated, stopCamera, clearPosMemoryState, navigate]);

  const handleConfirmLogout = useCallback(async () => {
    if (isLoggingOutRef.current) return;
    isLoggingOutRef.current = true;
    setLoggingOut(true);
    try {
      stopCamera();
      await stopRegisteredPosSignalRConnections();
      await logoutSession(refreshToken || null).catch(() => {});
      clearPosScopedStorage();
      clearPosMemoryState();
      setLogoutModalOpen(false);
      // Clear AuthContext, revoke local tokens, and broadcast logout to other tabs
      authLogout({ skipRemote: true, broadcast: true });
      toast.success('Logged out successfully.');
      navigate('/login', { replace: true });
    } finally {
      setLoggingOut(false);
      isLoggingOutRef.current = false;
    }
  }, [stopCamera, refreshToken, clearPosMemoryState, authLogout, navigate]);

  const handleBackToArppb = useCallback(() => {
    stopCamera();
    navigate('/dashboard');
  }, [stopCamera, navigate]);

  const handleMyProfile = useCallback(() => {
    stopCamera();
    const role = String(currentUser?.role || session?.ownerType || '').toLowerCase();
    if (role.includes('customer')) {
      navigate('/customer/profile');
    } else if (role.includes('vendor')) {
      navigate('/vendor/profile');
    } else {
      navigate('/dashboard');
    }
  }, [stopCamera, currentUser?.role, session?.ownerType, navigate]);

  const loadSession = useCallback(async () => {
    setLoadingSession(true);
    setSessionError('');
    try {
      const s = await posService.getSession();
      setSession(s);
    } catch (err) {
      setSession(null);
      setSessionError(err?.response?.data?.message || err?.message || 'Access denied. Your account is not authorized for POS billing.');
    } finally {
      setLoadingSession(false);
    }
  }, []);

  useEffect(() => { loadSession(); }, [loadSession]);

  const loadCatalog = useCallback(async () => {
    if (!session?.authorized) return;
    setLoadingProducts(true);
    try {
      if (session?.ownerType === 'Customer') {
        const retail = await posService.getRetailProducts(search.trim() || undefined);
        const activeItems = (Array.isArray(retail) ? retail : [])
          .filter((p) => p.status === 'Active' && Number(p.availableStock) > 0 && (!selectedCategory || p.category === selectedCategory))
          .map((p) => ({
            id: p.id,
            sku: p.sku,
            barcode: p.barcode,
            name: p.productName,
            category: p.category || 'General',
            unit: p.unit,
            sellingPrice: p.sellingPrice,
            availableStock: p.availableStock,
            imageUrl: p.imageUrl,
            sourceType: p.sourceType,
          }));
        setProducts(activeItems);
        const cats = [...new Set((Array.isArray(retail) ? retail : []).map((p) => p.category).filter(Boolean))];
        setCategories(cats.map((c) => ({ category: c, productCount: activeItems.filter((i) => i.category === c).length })));
      } else {
        const [prodRes, catRes] = await Promise.all([
          posService.getProducts({ search: search.trim() || undefined, category: selectedCategory || undefined, page: 1, pageSize: 40 }),
          posService.getCategories(),
        ]);
        setProducts(prodRes?.items || []);
        setCategories(Array.isArray(catRes) ? catRes : []);
      }
    } catch (err) {
      toast.error(err?.message || 'Failed to load POS catalog.');
    } finally {
      setLoadingProducts(false);
    }
  }, [session?.authorized, session?.ownerType, search, selectedCategory]);

  useEffect(() => {
    const t = setTimeout(loadCatalog, 200);
    return () => clearTimeout(t);
  }, [loadCatalog]);

  const loadSecondaryData = useCallback(async () => {
    if (!session?.authorized) return;
    try {
      if (activeTab === 'dashboard' || activeTab === 'reports') {
        setDashboard(await posService.getDashboard());
      } else if (activeTab === 'orders' || activeTab === 'payments') {
        const res = await posService.getOrders({ page: 1, pageSize: 50 });
        setOrders(res?.items || []);
      } else if (activeTab === 'customers') {
        setCustomers(await posService.searchCustomers(''));
      } else if (activeTab === 'returns') {
        setReturnsList(await posService.getReturns());
      }
    } catch (err) {
      toast.error(err?.message || 'Unable to load POS data.');
    }
  }, [session?.authorized, activeTab]);

  useEffect(() => { loadSecondaryData(); }, [loadSecondaryData]);

  const addToCart = useCallback((product) => {
    if (!product || Number(product.availableStock) <= 0) {
      toast.error(`${product?.name || 'Product'} is out of stock.`);
      return;
    }
    setCart((prev) => {
      const existing = prev.find((i) => i.product.id === product.id);
      if (existing) {
        if (existing.quantity + 1 > Number(product.availableStock)) {
          toast.warning(`Max available stock reached (${product.availableStock} ${product.unit}).`);
          return prev;
        }
        return prev.map((i) => i.product.id === product.id ? { ...i, quantity: i.quantity + 1 } : i);
      }
      return [...prev, { product, quantity: 1 }];
    });
    toast.success(`Added ${product.name}`);
  }, []);

  const updateQty = (productId, delta) => {
    setCart((prev) =>
      prev
        .map((i) => {
          if (i.product.id !== productId) return i;
          const next = Number((i.quantity + delta).toFixed(3));
          if (next <= 0) return null;
          if (next > Number(i.product.availableStock)) {
            toast.warning(`Only ${i.product.availableStock} ${i.product.unit} available.`);
            return i;
          }
          return { ...i, quantity: next };
        })
        .filter(Boolean)
    );
  };

  const lookupAndAddBarcode = useCallback(async (rawCode) => {
    const code = String(rawCode || '').trim();
    if (!code) return false;
    try {
      let prod = null;
      if (session?.ownerType === 'Customer') {
        const lower = code.toLowerCase();
        prod = products.find(
          (p) =>
            String(p.barcode || '').toLowerCase() === lower ||
            String(p.sku || '').toLowerCase() === lower
        );
        if (!prod) {
          toast.error(`Product not found for barcode: ${code}`);
          return false;
        }
      } else {
        prod = await posService.getProductByBarcode(code);
      }
      addToCart(prod);
      setRecentScanned((prev) => [prod, ...prev.filter((p) => p.id !== prod.id)].slice(0, 6));
      return true;
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || `Product not found for barcode: ${code}`);
      return false;
    }
  }, [session?.ownerType, products, addToCart]);

  const handleBarcodeLookup = async (e) => {
    e?.preventDefault();
    const ok = await lookupAndAddBarcode(barcodeInput);
    if (ok) setBarcodeInput('');
  };

  const toggleCamera = async () => {
    if (cameraOpen) { stopCamera(); return; }
    if (!navigator.mediaDevices?.getUserMedia) {
      toast.error('Camera scanning is not supported in this browser.');
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' } });
      streamRef.current = stream;
      setCameraOpen(true);
      setTimeout(() => {
        if (videoRef.current) videoRef.current.srcObject = stream;
      }, 100);
    } catch {
      toast.error('Camera permission denied or unavailable.');
    }
  };

  const totals = useMemo(() => {
    const subtotal = cart.reduce((s, i) => s + Number(i.product.sellingPrice) * Number(i.quantity), 0);
    const disc = Math.min(subtotal, Math.max(0, Number(discountAmount) || 0));
    const taxable = subtotal - disc;
    const tax = taxable * (Math.max(0, Number(taxRate) || 0) / 100);
    const grandTotal = Number((taxable + tax).toFixed(2));
    return {
      subtotal: Number(subtotal.toFixed(2)),
      disc: Number(disc.toFixed(2)),
      tax: Number(tax.toFixed(2)),
      grandTotal,
    };
  }, [cart, discountAmount, taxRate]);

  const openPaymentModal = () => {
    if (cart.length === 0) { toast.error('Cart is empty.'); return; }
    checkoutKeyRef.current = `POS-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    setPaymentMethod('Cash');
    setPaymentAmount(String(totals.grandTotal.toFixed(2)));
    setReceivedAmount(String(totals.grandTotal.toFixed(2)));
    setUtrRef('');
    setPaymentModalOpen(true);
  };

  const handleCheckout = async () => {
    if (submittingCheckout) return;
    const payAmt = Number(paymentAmount) || totals.grandTotal;
    if (paymentMethod !== 'Cash' && !utrRef.trim()) {
      toast.error('Please enter the UTR / transaction reference number.');
      return;
    }
    setSubmittingCheckout(true);
    try {
      const order = await posService.checkout({
        storeId: session?.storeId || null,
        customerName: customerName.trim() || 'Walk-in Customer',
        customerMobile: customerMobile.trim() || null,
        paymentMethod,
        paymentAmount: payAmt,
        receivedAmount: Number(receivedAmount) || payAmt,
        discountAmount: totals.disc,
        additionalCharges: 0,
        transactionReference: paymentMethod === 'Cash' ? null : utrRef.trim(),
        idempotencyKey: checkoutKeyRef.current,
        items: cart.map((i) => ({
          productId: i.product.id,
          quantity: i.quantity,
          discountAmount: 0,
          taxRate: Number(taxRate) || 0,
        })),
      });
      toast.success(`Invoice ${order.invoiceNumber} created.`);
      setPaymentModalOpen(false);
      setCart([]);
      setDiscountAmount(0);
      setUtrRef('');
      setThermalMode(true);
      setInvoiceOrder(order);
      loadCatalog();
      window.setTimeout(() => window.print(), 300);
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || 'Checkout failed.');
    } finally {
      setSubmittingCheckout(false);
    }
  };

  const handleCreateStore = useCallback(async (payload) => {
    setCreatingStore(true);
    setStoreSetupError('');
    try {
      await posService.createStore(payload);
      toast.success('Store created! Welcome to AgriConnect POS.');
      await loadSession();
      setActiveTab('dashboard');
    } catch (err) {
      setStoreSetupError(err?.response?.data?.message || err?.message || 'Failed to create store.');
    } finally {
      setCreatingStore(false);
    }
  }, [loadSession]);

  const needsStoreSetup = session?.sessionState === 'NEEDS_STORE_SETUP';

  if (loadingSession) {
    return (
      <div className="min-h-screen bg-[#FBFAF1] flex items-center justify-center gap-2 text-[#094C3D] font-semibold">
        <Loader2 className="w-5 h-5 animate-spin" /> Loading AgriConnect POS...
      </div>
    );
  }

  if (!session?.authorized && !needsStoreSetup) {
    return (
      <div className="min-h-screen bg-[#FBFAF1] flex items-center justify-center p-6">
        <div className="max-w-md w-full bg-white rounded-2xl border border-[#E3EBD6] shadow-lg p-7 text-center space-y-4">
          <div className="w-12 h-12 mx-auto rounded-full bg-amber-50 border border-amber-200 flex items-center justify-center text-amber-700">
            <ShieldAlert className="w-6 h-6" />
          </div>
          <h1 className="text-lg font-extrabold text-[#112E32]">POS Access Denied</h1>
          <p className="text-sm text-[#415B60]">
            {sessionError || 'Only authorized Vendor owners, store managers, or assigned POS cashiers can access this terminal.'}
          </p>
          <div className="flex items-center justify-center gap-2 pt-1">
            <button
              type="button"
              onClick={loadSession}
              className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl border border-[#094C3D] text-[#094C3D] text-sm font-bold hover:bg-[#E3EBD6]/50 cursor-pointer"
            >
              <RotateCcw className="w-4 h-4" /> Retry
            </button>
            <a
              href="/customer/profile"
              className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-[#094C3D] text-white text-sm font-bold hover:bg-[#0D5E4C]"
            >
              <ArrowLeft className="w-4 h-4" /> Back to Profile
            </a>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen flex bg-[#F4F7F4] text-[#112E32]">
      {/* Dark Green Sidebar */}
      <aside className={`${sidebarCollapsed ? 'w-16' : 'w-56'} shrink-0 bg-[#094C3D] text-white flex flex-col transition-all duration-200`}>
        <div className={`px-3 py-4 border-b border-white/10 flex items-center ${sidebarCollapsed ? 'justify-center' : 'justify-between gap-2'}`}>
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-9 h-9 rounded-xl bg-[#0D5E4C] border border-[#D6ED92]/40 flex items-center justify-center text-[#D6ED92] shrink-0">
              <Sprout className="w-5 h-5" />
            </div>
            {!sidebarCollapsed && (
              <div className="min-w-0">
                <div className="font-extrabold text-sm leading-tight truncate">AgriConnect POS</div>
                <div className="text-[10px] text-[#D6ED92] truncate">{session.businessName}</div>
              </div>
            )}
          </div>
          {!sidebarCollapsed && (
            <button
              type="button"
              onClick={() => setSidebarCollapsed(true)}
              aria-label="Collapse sidebar"
              title="Collapse sidebar"
              className="p-1.5 rounded-lg text-white/75 hover:bg-white/10 hover:text-white cursor-pointer shrink-0"
            >
              <PanelLeftClose className="w-4 h-4" />
            </button>
          )}
        </div>
        {sidebarCollapsed && (
          <div className="pt-2 flex justify-center">
            <button
              type="button"
              onClick={() => setSidebarCollapsed(false)}
              aria-label="Expand sidebar"
              title="Expand sidebar"
              className="p-1.5 rounded-lg text-white/75 hover:bg-white/10 hover:text-white cursor-pointer"
            >
              <PanelLeftOpen className="w-4 h-4" />
            </button>
          </div>
        )}
        <nav className="flex-1 p-2.5 space-y-1 overflow-y-auto">
          {NAV_ITEMS.map(({ key, label, icon: Icon }) => (
            <button
              key={key}
              type="button"
              title={sidebarCollapsed ? label : undefined}
              onClick={() => setActiveTab(key)}
              className={`w-full flex items-center ${sidebarCollapsed ? 'justify-center px-0' : 'gap-2.5 px-3'} py-2 rounded-xl text-xs font-semibold transition-colors cursor-pointer ${
                activeTab === key
                  ? 'bg-[#D6ED92] text-[#094C3D] font-bold'
                  : 'text-white/85 hover:bg-white/10'
              }`}
            >
              <Icon className="w-4 h-4 shrink-0" />
              {!sidebarCollapsed && <span className="truncate">{label}</span>}
            </button>
          ))}
        </nav>
        <div className="p-2.5 border-t border-white/10 space-y-1.5">
          <button
            type="button"
            onClick={handleBackToArppb}
            title={sidebarCollapsed ? 'Back to ARPPB' : undefined}
            className={`w-full inline-flex items-center justify-center ${sidebarCollapsed ? 'px-0' : 'gap-1.5 px-3'} py-2 rounded-xl bg-white/10 hover:bg-white/20 text-xs font-semibold transition-colors cursor-pointer`}
          >
            <ArrowLeft className="w-3.5 h-3.5 shrink-0" />
            {!sidebarCollapsed && <span>Back to ARPPB</span>}
          </button>
          <button
            type="button"
            onClick={() => setLogoutModalOpen(true)}
            title={sidebarCollapsed ? 'Logout' : undefined}
            aria-label="Logout"
            className={`w-full inline-flex items-center justify-center ${sidebarCollapsed ? 'px-0' : 'gap-1.5 px-3'} py-2 rounded-xl text-red-200 hover:bg-red-500/20 hover:text-red-100 text-xs font-semibold transition-colors cursor-pointer`}
          >
            <LogOut className="w-3.5 h-3.5 text-red-300 shrink-0" />
            {!sidebarCollapsed && <span>Logout</span>}
          </button>
        </div>
      </aside>

      {/* Main Workspace */}
      <div className="flex-1 flex flex-col min-w-0">
        {needsStoreSetup && activeTab !== 'settings' && (
          <div className="bg-amber-50 border-b border-amber-200 px-4 py-2.5 flex items-center justify-between gap-3 text-xs text-amber-900">
            <span className="font-medium">
              Store setup is not complete yet. Configure your store profile to enable live billing and inventory.
            </span>
            <button
              type="button"
              onClick={() => setActiveTab('settings')}
              className="px-3 py-1 rounded-lg bg-[#094C3D] text-white font-bold hover:bg-[#0D5E4C] cursor-pointer shrink-0"
            >
              Set Up Store
            </button>
          </div>
        )}
        {/* Top Bar */}
        <header className="h-14 bg-white border-b border-[#E3EBD6] px-4 flex items-center justify-between gap-3 shrink-0">
          <div className="flex items-center gap-2 min-w-0">
            <Store className="w-4 h-4 text-[#094C3D]" />
            <span className="font-bold text-sm truncate">{session.businessName}</span>
            <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-[#E3EBD6] text-[#094C3D]">{session.posRole}</span>
          </div>
          <PosProfileMenu
            userName={session.cashierName}
            storeName={session.businessName}
            roleLabel={session.posRole}
            onMyProfile={handleMyProfile}
            onStoreDetails={() => setActiveTab('settings')}
            onSettings={() => setActiveTab('settings')}
            onBackToArppb={handleBackToArppb}
            onLogoutClick={() => setLogoutModalOpen(true)}
          />
        </header>

        <main className="flex-1 p-4 overflow-y-auto">
          {activeTab === 'billing' && (
            <div className="grid grid-cols-1 lg:grid-cols-12 gap-4 items-start">
              {/* Left: Barcode Scanner */}
              <div className="lg:col-span-3 bg-white rounded-2xl border border-[#E3EBD6] p-4 space-y-3">
                <div className="flex items-center gap-2 font-bold text-sm text-[#094C3D]">
                  <ScanBarcode className="w-4 h-4" /> Scan Product Barcode
                </div>
                <form onSubmit={handleBarcodeLookup} className="space-y-2">
                  <input
                    value={barcodeInput}
                    onChange={(e) => setBarcodeInput(e.target.value)}
                    placeholder="Scan barcode or enter SKU..."
                    className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-xs focus:outline-none focus:border-[#094C3D]"
                  />
                  <div className="flex gap-2">
                    <button type="submit" className="flex-1 h-9 rounded-xl bg-[#094C3D] text-white text-xs font-bold cursor-pointer">
                      Add by SKU
                    </button>
                    <button
                      type="button"
                      onClick={toggleCamera}
                      className="h-9 px-3 rounded-xl border border-[#094C3D] text-[#094C3D] text-xs font-bold inline-flex items-center gap-1 cursor-pointer"
                    >
                      {cameraOpen ? <CameraOff className="w-3.5 h-3.5" /> : <Camera className="w-3.5 h-3.5" />}
                    </button>
                  </div>
                </form>
                {cameraOpen && (
                  <video ref={videoRef} autoPlay playsInline muted className="w-full h-36 rounded-xl bg-black object-cover" />
                )}
                {recentScanned.length > 0 && (
                  <div className="pt-2 border-t border-[#E3EBD6] space-y-1.5">
                    <div className="text-[11px] font-bold text-[#415B60] uppercase">Recently Scanned</div>
                    {recentScanned.map((p) => (
                      <button
                        key={p.id}
                        type="button"
                        onClick={() => addToCart(p)}
                        className="w-full text-left px-2.5 py-1.5 rounded-lg bg-[#F4F7F4] hover:bg-[#E3EBD6] text-xs flex justify-between cursor-pointer"
                      >
                        <span className="truncate font-semibold">{p.name}</span>
                        <span className="font-bold text-[#094C3D]">{formatCurrency(p.sellingPrice)}</span>
                      </button>
                    ))}
                  </div>
                )}
              </div>

              {/* Middle: Product Catalog */}
              <div className="lg:col-span-5 bg-white rounded-2xl border border-[#E3EBD6] p-4 space-y-3">
                <div className="flex gap-2">
                  <div className="relative flex-1">
                    <Search className="w-4 h-4 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2" />
                    <input
                      value={search}
                      onChange={(e) => setSearch(e.target.value)}
                      placeholder="Search products or SKU..."
                      className="w-full h-10 pl-9 pr-3 rounded-xl border border-[#CBD5E1] text-xs focus:outline-none focus:border-[#094C3D]"
                    />
                  </div>
                  <select
                    value={selectedCategory}
                    onChange={(e) => setSelectedCategory(e.target.value)}
                    className="h-10 px-3 rounded-xl border border-[#CBD5E1] text-xs bg-white"
                  >
                    <option value="">All Categories</option>
                    {categories.map((c) => (
                      <option key={c.category} value={c.category}>{c.category}</option>
                    ))}
                  </select>
                </div>

                {loadingProducts ? (
                  <div className="py-10 text-center text-xs text-[#64748B]">Loading catalog...</div>
                ) : (
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 max-h-[65vh] overflow-y-auto pr-1">
                    {products.map((p) => {
                      const out = Number(p.availableStock) <= 0;
                      return (
                        <div key={p.id} className="border border-[#E3EBD6] rounded-xl p-2.5 flex flex-col justify-between gap-2 bg-[#FBFAF1]/60">
                          <div>
                            <div className="font-bold text-xs text-[#112E32] truncate">{p.name}</div>
                            <div className="text-[10px] text-[#64748B] font-mono">{p.sku} • {p.category}</div>
                          </div>
                          <div className="flex items-center justify-between gap-2">
                            <div>
                              <div className="text-xs font-extrabold text-[#094C3D]">{formatCurrency(p.sellingPrice)}</div>
                              <div className={`text-[10px] font-semibold ${out ? 'text-red-600' : 'text-[#415B60]'}`}>
                                {out ? 'Out of stock' : `${p.availableStock} ${p.unit}`}
                              </div>
                            </div>
                            <button
                              type="button"
                              disabled={out}
                              onClick={() => addToCart(p)}
                              className="h-8 px-3 rounded-lg bg-[#094C3D] text-white text-xs font-bold disabled:opacity-40 cursor-pointer"
                            >
                              Add
                            </button>
                          </div>
                        </div>
                      );
                    })}
                    {products.length === 0 && (
                      <div className="col-span-2 py-8 text-center text-xs text-[#64748B]">No products found.</div>
                    )}
                  </div>
                )}
              </div>

              {/* Right: Current Cart */}
              <div className="lg:col-span-4 bg-white rounded-2xl border border-[#E3EBD6] p-4 space-y-3">
                <div className="flex items-center justify-between">
                  <span className="font-bold text-sm text-[#094C3D]">Current Cart ({cart.length})</span>
                  {cart.length > 0 && (
                    <button type="button" onClick={() => setCart([])} className="text-[11px] font-semibold text-red-600 cursor-pointer">
                      Clear
                    </button>
                  )}
                </div>

                <div className="grid grid-cols-2 gap-2">
                  <input value={customerName} onChange={(e) => setCustomerName(e.target.value)} placeholder="Customer name" className="h-9 px-2.5 rounded-lg border border-[#CBD5E1] text-xs" />
                  <input value={customerMobile} onChange={(e) => setCustomerMobile(e.target.value)} placeholder="Mobile (optional)" className="h-9 px-2.5 rounded-lg border border-[#CBD5E1] text-xs" />
                </div>

                <div className="space-y-2 max-h-60 overflow-y-auto pr-1">
                  {cart.map(({ product, quantity }) => (
                    <div key={product.id} className="border border-[#E3EBD6] rounded-xl p-2 flex items-center justify-between gap-2 text-xs">
                      <div className="min-w-0 flex-1">
                        <div className="font-bold truncate">{product.name}</div>
                        <div className="text-[10px] text-[#64748B]">{formatCurrency(product.sellingPrice)} / {product.unit}</div>
                      </div>
                      <div className="flex items-center gap-1">
                        <button type="button" onClick={() => updateQty(product.id, -1)} className="w-6 h-6 rounded bg-[#E3EBD6] flex items-center justify-center cursor-pointer"><Minus className="w-3 h-3" /></button>
                        <span className="w-7 text-center font-bold">{quantity}</span>
                        <button type="button" onClick={() => updateQty(product.id, 1)} className="w-6 h-6 rounded bg-[#E3EBD6] flex items-center justify-center cursor-pointer"><Plus className="w-3 h-3" /></button>
                        <button type="button" onClick={() => setCart((p) => p.filter((x) => x.product.id !== product.id))} className="ml-1 text-red-500 cursor-pointer"><Trash2 className="w-3.5 h-3.5" /></button>
                      </div>
                    </div>
                  ))}
                  {cart.length === 0 && <div className="py-6 text-center text-xs text-[#64748B]">Scan or add products to begin billing.</div>}
                </div>

                <div className="grid grid-cols-2 gap-2 pt-2 border-t border-[#E3EBD6] text-xs">
                  <label className="space-y-1">
                    <span className="text-[#415B60] font-semibold">Discount (₹)</span>
                    <input type="number" min="0" value={discountAmount} onChange={(e) => setDiscountAmount(e.target.value)} className="w-full h-9 px-2.5 rounded-lg border border-[#CBD5E1]" />
                  </label>
                  <label className="space-y-1">
                    <span className="text-[#415B60] font-semibold">Tax / GST (%)</span>
                    <input type="number" min="0" max="28" value={taxRate} onChange={(e) => setTaxRate(e.target.value)} className="w-full h-9 px-2.5 rounded-lg border border-[#CBD5E1]" />
                  </label>
                </div>

                <div className="rounded-xl bg-[#094C3D] text-white p-3.5 space-y-1.5 text-xs">
                  <div className="flex justify-between"><span className="text-white/80">Subtotal</span><span>{formatCurrency(totals.subtotal)}</span></div>
                  <div className="flex justify-between"><span className="text-white/80">Discount</span><span>-{formatCurrency(totals.disc)}</span></div>
                  <div className="flex justify-between"><span className="text-white/80">Tax / GST</span><span>{formatCurrency(totals.tax)}</span></div>
                  <div className="flex justify-between pt-2 border-t border-white/20 text-sm font-extrabold text-[#D6ED92]">
                    <span>Grand Total</span>
                    <span className="text-white">{formatCurrency(totals.grandTotal)}</span>
                  </div>
                </div>

                <button
                  type="button"
                  disabled={cart.length === 0}
                  onClick={openPaymentModal}
                  className="w-full h-11 rounded-xl bg-[#094C3D] hover:bg-[#0D5E4C] text-white font-bold text-sm disabled:opacity-50 cursor-pointer"
                >
                  Proceed to Payment • {formatCurrency(totals.grandTotal)}
                </button>
              </div>
            </div>
          )}

          {(activeTab === 'dashboard' || activeTab === 'reports') && (
            <PosDashboardView
              dashboard={dashboard}
              orders={orders}
              products={products}
              onNavigate={setActiveTab}
              onOpenInvoice={setInvoiceOrder}
            />
          )}

          {activeTab === 'products' && (
            <PosProductsModule onActivated={loadCatalog} />
          )}

          {activeTab === 'inventory' && (
            <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-hidden">
              <table className="w-full text-xs text-left">
                <thead className="bg-[#E3EBD6] text-[#094C3D] uppercase text-[10.5px]">
                  <tr><th className="p-3">SKU</th><th className="p-3">Product</th><th className="p-3">Category</th><th className="p-3 text-right">Price</th><th className="p-3 text-right">Stock</th></tr>
                </thead>
                <tbody className="divide-y divide-[#E3EBD6]">
                  {products.map((p) => (
                    <tr key={p.id}>
                      <td className="p-3 font-mono">{p.sku}</td>
                      <td className="p-3 font-bold">{p.name}</td>
                      <td className="p-3">{p.category}</td>
                      <td className="p-3 text-right font-semibold">{formatCurrency(p.sellingPrice)}</td>
                      <td className={`p-3 text-right font-bold ${Number(p.availableStock) <= 0 ? 'text-red-600' : 'text-[#094C3D]'}`}>{p.availableStock} {p.unit}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          {(activeTab === 'orders' || activeTab === 'payments') && (
            <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-hidden">
              <table className="w-full text-xs text-left">
                <thead className="bg-[#E3EBD6] text-[#094C3D] uppercase text-[10.5px]">
                  <tr><th className="p-3">Invoice</th><th className="p-3">Customer</th><th className="p-3 text-right">Total</th><th className="p-3 text-right">Paid</th><th className="p-3">Status</th><th className="p-3 text-right">Action</th></tr>
                </thead>
                <tbody className="divide-y divide-[#E3EBD6]">
                  {orders.map((o) => (
                    <tr key={o.id}>
                      <td className="p-3 font-mono font-bold text-[#094C3D]">{o.invoiceNumber}</td>
                      <td className="p-3">{o.customerName}</td>
                      <td className="p-3 text-right font-bold">{formatCurrency(o.grandTotal)}</td>
                      <td className="p-3 text-right">{formatCurrency(o.verifiedPaidAmount)}</td>
                      <td className="p-3"><span className="px-2 py-0.5 rounded-full bg-[#E3EBD6] text-[#094C3D] font-bold text-[10px]">{o.paymentStatus}</span></td>
                      <td className="p-3 text-right">
                        <button type="button" onClick={async () => setInvoiceOrder(await posService.getOrderById(o.id))} className="px-2.5 py-1 rounded-lg bg-[#094C3D] text-white text-[11px] font-bold cursor-pointer">
                          Invoice
                        </button>
                      </td>
                    </tr>
                  ))}
                  {orders.length === 0 && <tr><td colSpan={6} className="p-6 text-center text-[#64748B]">No POS orders yet.</td></tr>}
                </tbody>
              </table>
            </div>
          )}

          {activeTab === 'customers' && (
            <div className="space-y-4">
              <form
                onSubmit={async (e) => {
                  e.preventDefault();
                  try {
                    await posService.createCustomer(newCustomer);
                    toast.success('Walk-in customer saved.');
                    setNewCustomer({ customerName: '', mobile: '', email: '', address: '', gstin: '' });
                    loadSecondaryData();
                  } catch (err) { toast.error(err?.message || 'Failed to save customer.'); }
                }}
                className="bg-white rounded-2xl border border-[#E3EBD6] p-4 grid grid-cols-1 md:grid-cols-5 gap-2"
              >
                <input required placeholder="Name" value={newCustomer.customerName} onChange={(e) => setNewCustomer((p) => ({ ...p, customerName: e.target.value }))} className="h-9 px-3 rounded-lg border border-[#CBD5E1] text-xs" />
                <input required placeholder="Mobile" value={newCustomer.mobile} onChange={(e) => setNewCustomer((p) => ({ ...p, mobile: e.target.value }))} className="h-9 px-3 rounded-lg border border-[#CBD5E1] text-xs" />
                <input placeholder="Email" value={newCustomer.email} onChange={(e) => setNewCustomer((p) => ({ ...p, email: e.target.value }))} className="h-9 px-3 rounded-lg border border-[#CBD5E1] text-xs" />
                <input placeholder="GSTIN" value={newCustomer.gstin} onChange={(e) => setNewCustomer((p) => ({ ...p, gstin: e.target.value }))} className="h-9 px-3 rounded-lg border border-[#CBD5E1] text-xs" />
                <button type="submit" className="h-9 rounded-lg bg-[#094C3D] text-white text-xs font-bold cursor-pointer">Add Walk-in</button>
              </form>
              <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-hidden">
                <table className="w-full text-xs text-left">
                  <thead className="bg-[#E3EBD6] text-[#094C3D] uppercase text-[10.5px]">
                    <tr><th className="p-3">Name</th><th className="p-3">Mobile</th><th className="p-3">Email</th><th className="p-3">GSTIN</th></tr>
                  </thead>
                  <tbody className="divide-y divide-[#E3EBD6]">
                    {customers.map((c) => (
                      <tr key={c.id}><td className="p-3 font-bold">{c.customerName}</td><td className="p-3">{c.mobile}</td><td className="p-3">{c.email || '—'}</td><td className="p-3 font-mono">{c.gstin || '—'}</td></tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {activeTab === 'returns' && (
            <div className="space-y-4">
              <div className="bg-white rounded-2xl border border-[#E3EBD6] p-4 flex gap-2">
                <input placeholder="Search invoice (e.g. POS-000001)" value={returnForm.invoiceNumber} onChange={(e) => setReturnForm((p) => ({ ...p, invoiceNumber: e.target.value }))} className="flex-1 h-9 px-3 rounded-lg border border-[#CBD5E1] text-xs" />
                <button
                  type="button"
                  onClick={async () => {
                    try {
                      const found = await posService.getOrderById(returnForm.invoiceNumber.trim());
                      setReturnForm((p) => ({ ...p, order: found }));
                    } catch {
                      toast.error('Invoice not found.');
                    }
                  }}
                  className="h-9 px-4 rounded-lg bg-[#094C3D] text-white text-xs font-bold cursor-pointer"
                >
                  Load Invoice
                </button>
              </div>
              <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-hidden">
                <table className="w-full text-xs text-left">
                  <thead className="bg-[#E3EBD6] text-[#094C3D] uppercase text-[10.5px]">
                    <tr><th className="p-3">Return #</th><th className="p-3">Invoice #</th><th className="p-3">Reason</th><th className="p-3 text-right">Refund</th></tr>
                  </thead>
                  <tbody className="divide-y divide-[#E3EBD6]">
                    {returnsList.map((r) => (
                      <tr key={r.id}><td className="p-3 font-mono font-bold">{r.returnNumber}</td><td className="p-3 font-mono">{r.invoiceNumber}</td><td className="p-3">{r.reason}</td><td className="p-3 text-right font-bold">{formatCurrency(r.totalRefundAmount)}</td></tr>
                    ))}
                    {returnsList.length === 0 && <tr><td colSpan={4} className="p-6 text-center text-[#64748B]">No returns recorded.</td></tr>}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {activeTab === 'settings' && (
            needsStoreSetup ? (
              <PosStoreSetup
                onCreateStore={handleCreateStore}
                submitting={creatingStore}
                error={storeSetupError}
              />
            ) : (
              <div className="bg-white rounded-2xl border border-[#E3EBD6] p-5 space-y-2 text-sm max-w-xl">
                <div className="font-extrabold text-[#094C3D]">Store &amp; Terminal Details</div>
                <div><strong>Business:</strong> {session.businessName}</div>
                <div><strong>Role:</strong> {session.posRole}</div>
                <div><strong>Owner Type:</strong> {session.ownerType}</div>
                <div><strong>GSTIN:</strong> {session.gstin || 'Not configured'}</div>
                <div><strong>Address:</strong> {session.businessAddress || 'Not configured'}</div>
                <div><strong>Bank:</strong> {session.bankName || 'Not configured'}</div>
                <div><strong>UPI ID:</strong> {session.upiId || 'Not configured'}</div>
              </div>
            )
          )}
        </main>
      </div>

      {/* Payment Modal */}
      {paymentModalOpen && (
        <div className="fixed inset-0 z-50 bg-black/50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4">
            <div className="flex justify-between items-center">
              <h3 className="font-extrabold text-base text-[#094C3D]">Complete Payment</h3>
              <button type="button" onClick={() => setPaymentModalOpen(false)} className="cursor-pointer"><X className="w-4 h-4" /></button>
            </div>
            <div className="grid grid-cols-4 gap-2">
              {['Cash', 'UPI', 'BankTransfer', 'Card'].map((m) => (
                <button key={m} type="button" onClick={() => setPaymentMethod(m)} className={`py-2 rounded-xl text-xs font-bold border cursor-pointer ${paymentMethod === m ? 'bg-[#094C3D] text-white border-[#094C3D]' : 'border-[#CBD5E1] text-[#112E32]'}`}>
                  {m === 'BankTransfer' ? 'Bank' : m}
                </button>
              ))}
            </div>
            <label className="block text-xs space-y-1">
              <span className="font-semibold text-[#415B60]">Payable Amount (₹)</span>
              <input type="number" min="0.01" max={totals.grandTotal} value={paymentAmount} onChange={(e) => setPaymentAmount(e.target.value)} className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1]" />
            </label>
            {paymentMethod === 'Cash' ? (
              <div className="space-y-2 text-xs">
                <label className="block space-y-1">
                  <span className="font-semibold text-[#415B60]">Cash Received (₹)</span>
                  <input type="number" min="0" value={receivedAmount} onChange={(e) => setReceivedAmount(e.target.value)} className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1]" />
                </label>
                <div className="flex justify-between p-2.5 rounded-xl bg-[#E3EBD6] font-bold text-[#094C3D]">
                  <span>Change Due</span>
                  <span>{formatCurrency(Math.max(0, (Number(receivedAmount) || 0) - (Number(paymentAmount) || 0)))}</span>
                </div>
              </div>
            ) : (
              <div className="space-y-2 text-xs">
                {session.upiId && paymentMethod === 'UPI' && (
                  <div className="p-2.5 rounded-xl bg-[#E3EBD6] flex items-center justify-between">
                    <span className="font-mono font-bold text-[#094C3D]">{session.upiId}</span>
                    <button type="button" onClick={() => { navigator.clipboard.writeText(session.upiId); toast.success('UPI ID copied'); }} className="cursor-pointer"><Copy className="w-3.5 h-3.5" /></button>
                  </div>
                )}
                <label className="block space-y-1">
                  <span className="font-semibold text-[#415B60]">UTR / Transaction Reference</span>
                  <input value={utrRef} onChange={(e) => setUtrRef(e.target.value)} placeholder="Enter UTR reference..." className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1]" />
                </label>
                <p className="text-[11px] text-amber-700">Non-cash payments are recorded as <strong>Pending Verification</strong> until verified.</p>
              </div>
            )}
            <button type="button" disabled={submittingCheckout} onClick={handleCheckout} className="w-full h-11 rounded-xl bg-[#094C3D] text-white font-bold text-sm cursor-pointer disabled:opacity-60">
              {submittingCheckout ? 'Processing...' : 'Confirm & Generate Invoice'}
            </button>
          </div>
        </div>
      )}

      {/* Invoice Modal (A4 + 80mm thermal) */}
      {invoiceOrder && (
        <div className="fixed inset-0 z-50 bg-black/55 flex items-center justify-center p-4 overflow-y-auto">
          <div className={`bg-white rounded-2xl p-6 space-y-4 w-full ${thermalMode ? 'max-w-[320px]' : 'max-w-xl'}`}>
            <div className="flex justify-between items-center print:hidden">
              <div className="flex gap-2">
                <button type="button" onClick={() => setThermalMode(false)} className={`px-2.5 py-1 rounded-lg text-xs font-bold ${!thermalMode ? 'bg-[#094C3D] text-white' : 'bg-[#E3EBD6]'}`}>A4</button>
                <button type="button" onClick={() => setThermalMode(true)} className={`px-2.5 py-1 rounded-lg text-xs font-bold ${thermalMode ? 'bg-[#094C3D] text-white' : 'bg-[#E3EBD6]'}`}>80mm</button>
              </div>
              <div className="flex gap-2">
                <button type="button" onClick={() => window.print()} className="inline-flex items-center gap-1 px-3 py-1 rounded-lg bg-[#094C3D] text-white text-xs font-bold cursor-pointer"><Printer className="w-3.5 h-3.5" /> Print</button>
                <button type="button" onClick={() => setInvoiceOrder(null)} className="cursor-pointer"><X className="w-4 h-4" /></button>
              </div>
            </div>
            <div className="text-center border-b border-[#E3EBD6] pb-3">
              <div className="text-lg font-extrabold text-[#094C3D]">{session.businessName}</div>
              <div className="text-xs text-[#415B60]">AgriConnect POS Invoice • <strong>{invoiceOrder.invoiceNumber}</strong></div>
              <div className="text-[11px] text-[#64748B]">{invoiceOrder.customerName} • Status: {invoiceOrder.paymentStatus}</div>
            </div>
            <div className="space-y-1.5 text-xs">
              {(invoiceOrder.items || []).map((it) => (
                <div key={it.id} className="flex justify-between">
                  <span>{it.productName} × {it.quantity}</span>
                  <span className="font-bold">{formatCurrency(it.lineTotal)}</span>
                </div>
              ))}
            </div>
            <div className="border-t border-[#E3EBD6] pt-2 text-xs space-y-1">
              <div className="flex justify-between"><span>Grand Total</span><strong>{formatCurrency(invoiceOrder.grandTotal)}</strong></div>
              <div className="flex justify-between"><span>Verified Paid</span><strong>{formatCurrency(invoiceOrder.verifiedPaidAmount)}</strong></div>
              <div className="flex justify-between"><span>Remaining</span><strong>{formatCurrency(invoiceOrder.remainingBalance)}</strong></div>
            </div>
            <div className="text-center text-[11px] text-[#094C3D] font-semibold flex items-center justify-center gap-1">
              <CheckCircle2 className="w-3.5 h-3.5" /> Thank you for shopping with {session.businessName}
            </div>
          </div>
        </div>
      )}
      <CameraScannerModal
        open={cameraOpen}
        onClose={() => setCameraOpen(false)}
        onBarcodeDetected={lookupAndAddBarcode}
        recentScans={recentScanned}
        onUndoLast={() => {
          const last = recentScanned[0];
          if (last) updateQty(last.id, -1);
        }}
      />
      <PosLogoutModal
        open={logoutModalOpen}
        cartCount={cart.length}
        cartTotal={totals.grandTotal}
        loggingOut={loggingOut}
        onCancel={() => {
          if (!loggingOut) setLogoutModalOpen(false);
        }}
        onConfirm={handleConfirmLogout}
      />
    </div>
  );
}
