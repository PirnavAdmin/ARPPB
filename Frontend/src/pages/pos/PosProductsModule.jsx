import React, { useEffect, useState, useCallback } from 'react';
import {
  Package, Clock, Plus, Upload, Search, CheckCircle2, X, Download, RefreshCw,
} from 'lucide-react';
import { toast } from 'sonner';
import { posService } from '../../services/posService';
import { formatCurrency } from '../../utils/formatCurrency';

const CSV_TEMPLATE =
  'ProductName,Category,Brand,SKU,Barcode,PurchasePrice,MRP,SellingPrice,OpeningStock,Unit,GSTPercentage,MinimumStock,SupplierName,BatchNumber,ExpiryDate\n';

export default function PosProductsModule({ onActivated }) {
  const [subTab, setSubTab] = useState('all'); // all | pending | add | bulk
  const [products, setProducts] = useState([]);
  const [pending, setPending] = useState([]);
  const [summary, setSummary] = useState({ pendingProducts: 0, pendingPurchaseValue: 0, receivedToday: 0, readyToActivate: 0 });
  const [search, setSearch] = useState('');
  const [loading, setLoading] = useState(false);

  // Set Pricing Modal
  const [pricingItem, setPricingItem] = useState(null);
  const [pricingForm, setPricingForm] = useState({ sellingPrice: '', mrp: '', gstPercentage: '0', barcode: '', category: '', sku: '' });
  const [activating, setActivating] = useState(false);

  // Manual Add Product Form
  const [newProd, setNewProd] = useState({
    productName: '', brand: '', category: '', sku: '', barcode: '', unit: 'Kg',
    purchasePrice: '', mrp: '', sellingPrice: '', gstPercentage: '0', openingStock: '', minStock: '5',
    supplierName: '', batchNumber: '', expiryDate: '',
  });
  const [savingProd, setSavingProd] = useState(false);

  // Bulk CSV preview
  const [csvRows, setCsvRows] = useState([]);
  const [importingCsv, setImportingCsv] = useState(false);

  const loadAll = useCallback(async () => {
    setLoading(true);
    try {
      const [prods, pend, sum] = await Promise.all([
        posService.getRetailProducts(search.trim() || undefined).catch(() => []),
        posService.getPendingPricing().catch(() => []),
        posService.getPendingPricingSummary().catch(() => ({ pendingProducts: 0, pendingPurchaseValue: 0, receivedToday: 0, readyToActivate: 0 })),
      ]);
      setProducts(Array.isArray(prods) ? prods : []);
      setPending(Array.isArray(pend) ? pend : []);
      if (sum) setSummary(sum);
    } finally {
      setLoading(false);
    }
  }, [search]);

  useEffect(() => { loadAll(); }, [loadAll]);

  const openPricingModal = (item) => {
    setPricingItem(item);
    setPricingForm({
      sellingPrice: item.sellingPrice > 0 ? String(item.sellingPrice) : '',
      mrp: item.mrp > 0 ? String(item.mrp) : '',
      gstPercentage: String(item.gstPercentage ?? 0),
      barcode: item.barcode || '',
      category: item.category || '',
      sku: '',
    });
  };

  const purchasePrice = Number(pricingItem?.purchasePrice || 0);
  const sellingPrice = Number(pricingForm.sellingPrice || 0);
  const qty = Number(pricingItem?.receivedQty || 0);
  const unitProfit = sellingPrice - purchasePrice;
  const markupPct = purchasePrice > 0 ? (unitProfit / purchasePrice) * 100 : 0;
  const grossMarginPct = sellingPrice > 0 ? (unitProfit / sellingPrice) * 100 : 0;
  const potentialProfit = unitProfit * qty;

  const handleActivate = async (e) => {
    e.preventDefault();
    if (!pricingItem) return;
    setActivating(true);
    try {
      await posService.activatePendingPricing(pricingItem.id, {
        sellingPrice: Number(pricingForm.sellingPrice),
        mrp: Number(pricingForm.mrp || pricingForm.sellingPrice),
        gstPercentage: Number(pricingForm.gstPercentage || 0),
        barcode: pricingForm.barcode || null,
        category: pricingForm.category || null,
        sku: pricingForm.sku || null,
      });
      toast.success(`${pricingItem.productName} activated for billing.`);
      setPricingItem(null);
      await loadAll();
      if (typeof onActivated === 'function') onActivated();
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || 'Activation failed.');
    } finally {
      setActivating(false);
    }
  };

  const handleCreateProduct = async (activateImmediately) => {
    if (!newProd.productName.trim()) {
      toast.error('Product name is required.');
      return;
    }
    setSavingProd(true);
    try {
      await posService.createRetailProduct({
        productName: newProd.productName,
        brand: newProd.brand || null,
        category: newProd.category || null,
        sku: newProd.sku || null,
        barcode: newProd.barcode || null,
        unit: newProd.unit,
        purchasePrice: Number(newProd.purchasePrice || 0),
        mrp: Number(newProd.mrp || newProd.sellingPrice || 0),
        sellingPrice: Number(newProd.sellingPrice || 0),
        gstPercentage: Number(newProd.gstPercentage || 0),
        openingStock: Number(newProd.openingStock || 0),
        minStock: Number(newProd.minStock || 5),
        supplierName: newProd.supplierName || null,
        batchNumber: newProd.batchNumber || null,
        expiryDate: newProd.expiryDate || null,
        activateImmediately,
      });
      toast.success(activateImmediately ? 'Product saved & activated!' : 'Product saved as draft.');
      setNewProd({
        productName: '', brand: '', category: '', sku: '', barcode: '', unit: 'Kg',
        purchasePrice: '', mrp: '', sellingPrice: '', gstPercentage: '0', openingStock: '', minStock: '5',
        supplierName: '', batchNumber: '', expiryDate: '',
      });
      await loadAll();
      if (activateImmediately && typeof onActivated === 'function') onActivated();
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || 'Failed to save product.');
    } finally {
      setSavingProd(false);
    }
  };

  const downloadTemplate = () => {
    const blob = new Blob([CSV_TEMPLATE], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'ARPPB_POS_Product_Template.csv';
    a.click();
    URL.revokeObjectURL(url);
  };

  const handleConfirmCsvImport = async () => {
    const valid = csvRows.filter((r) => r._valid);
    if (valid.length === 0) {
      toast.error('No valid rows to import.');
      return;
    }
    setImportingCsv(true);
    try {
      const payload = valid.map((r) => ({
        productName: r.ProductName,
        category: r.Category || null,
        brand: r.Brand || null,
        sku: r.SKU || null,
        barcode: r.Barcode || null,
        purchasePrice: Number(r.PurchasePrice || 0),
        mrp: Number(r.MRP || r.SellingPrice || 0),
        sellingPrice: Number(r.SellingPrice || 0),
        openingStock: Number(r.OpeningStock || 0),
        unit: r.Unit || 'Kg',
        gstPercentage: Number(r.GSTPercentage || 0),
        minStock: Number(r.MinimumStock || 5),
        supplierName: r.SupplierName || null,
        batchNumber: r.BatchNumber || null,
        expiryDate: r.ExpiryDate || null,
        activateImmediately: Number(r.SellingPrice || 0) > 0,
      }));
      const res = await posService.confirmBulkImport(payload);
      toast.success(`Imported ${res?.imported ?? payload.length} product(s).`);
      setCsvRows([]);
      await loadAll();
      if (typeof onActivated === 'function') onActivated();
    } catch (err) {
      toast.error(err?.response?.data?.message || err?.message || 'Bulk import failed.');
    } finally {
      setImportingCsv(false);
    }
  };

  const handleCsvFile = (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      const lines = String(reader.result || '').split(/\r?\n/).filter(Boolean);
      if (lines.length < 2) {
        setCsvRows([]);
        return;
      }
      const headers = lines[0].split(',').map((h) => h.trim());
      const rows = lines.slice(1).map((line, idx) => {
        const vals = line.split(',').map((v) => v.trim());
        const obj = { _row: idx + 2 };
        headers.forEach((h, i) => { obj[h] = vals[i] || ''; });
        obj._valid = Boolean(obj.ProductName && Number(obj.OpeningStock) >= 0);
        return obj;
      });
      setCsvRows(rows);
    };
    reader.readAsText(file);
  };

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap gap-2">
          {[
            { key: 'all', label: `All Products (${products.length})`, icon: Package },
            { key: 'pending', label: `Pending Pricing (${summary.pendingProducts || pending.length})`, icon: Clock },
            { key: 'add', label: 'Add Product', icon: Plus },
            { key: 'bulk', label: 'Bulk Upload', icon: Upload },
          ].map(({ key, label, icon: Icon }) => (
            <button
              key={key}
              type="button"
              onClick={() => setSubTab(key)}
              className={`inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold border cursor-pointer ${
                subTab === key
                  ? 'bg-[#094C3D] text-white border-[#094C3D]'
                  : 'bg-white text-[#112E32] border-[#E3EBD6] hover:bg-[#E3EBD6]/40'
              }`}
            >
              <Icon className="w-3.5 h-3.5" />
              <span>{label}</span>
            </button>
          ))}
        </div>
        <button
          type="button"
          onClick={loadAll}
          className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl border border-[#CBD5E1] bg-white text-xs font-bold text-[#112E32] cursor-pointer"
        >
          <RefreshCw className={`w-3.5 h-3.5 ${loading ? 'animate-spin' : ''}`} /> Refresh
        </button>
      </div>

      {subTab === 'all' && (
        <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-hidden">
          <div className="p-3 border-b border-[#E3EBD6] flex items-center gap-2">
            <Search className="w-4 h-4 text-[#64748B]" />
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search products by name, SKU or barcode..."
              className="flex-1 text-xs outline-none"
            />
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-[#E3EBD6]/60 text-[#094C3D]">
                <tr>
                  <th className="text-left p-2.5">Product</th>
                  <th className="text-left p-2.5">SKU / Barcode</th>
                  <th className="text-left p-2.5">Source</th>
                  <th className="text-right p-2.5">Purchase</th>
                  <th className="text-right p-2.5">Selling</th>
                  <th className="text-right p-2.5">Available</th>
                  <th className="text-left p-2.5">Status</th>
                </tr>
              </thead>
              <tbody>
                {products.length === 0 ? (
                  <tr><td colSpan={7} className="p-6 text-center text-[#64748B]">No products yet. Add a product manually, import from Excel/CSV, or activate a Pending Pricing item.</td></tr>
                ) : (
                  products.map((p) => (
                    <tr key={p.id} className="border-t border-[#E3EBD6]">
                      <td className="p-2.5 font-semibold">{p.productName}</td>
                      <td className="p-2.5 text-[#415B60]">{p.sku}{p.barcode ? ` / ${p.barcode}` : ''}</td>
                      <td className="p-2.5"><span className="px-2 py-0.5 rounded-full bg-[#E3EBD6] text-[#094C3D] font-bold">{p.sourceType}</span></td>
                      <td className="p-2.5 text-right">{formatCurrency(p.purchasePrice)}</td>
                      <td className="p-2.5 text-right font-bold">{formatCurrency(p.sellingPrice)}</td>
                      <td className="p-2.5 text-right">{p.availableStock} {p.unit}</td>
                      <td className="p-2.5 font-bold text-[#087A1D]">{p.status}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {subTab === 'pending' && (
        <div className="space-y-3">
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
            {[
              ['Pending Products', summary.pendingProducts],
              ['Pending Value', formatCurrency(summary.pendingPurchaseValue)],
              ['Received Today', summary.receivedToday],
              ['Ready to Activate', summary.readyToActivate],
            ].map(([lbl, val]) => (
              <div key={lbl} className="bg-white rounded-2xl border border-[#E3EBD6] p-3">
                <div className="text-[11px] font-semibold text-[#64748B]">{lbl}</div>
                <div className="text-lg font-extrabold text-[#094C3D]">{val}</div>
              </div>
            ))}
          </div>
          <div className="bg-white rounded-2xl border border-[#E3EBD6] overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-[#E3EBD6]/60 text-[#094C3D]">
                <tr>
                  <th className="text-left p-2.5">Product</th>
                  <th className="text-left p-2.5">Order ID</th>
                  <th className="text-left p-2.5">Seller</th>
                  <th className="text-right p-2.5">Qty</th>
                  <th className="text-right p-2.5">Purchase Price</th>
                  <th className="text-right p-2.5">Action</th>
                </tr>
              </thead>
              <tbody>
                {pending.length === 0 ? (
                  <tr><td colSpan={6} className="p-6 text-center text-[#64748B]">No pending pricing receipts right now.</td></tr>
                ) : (
                  pending.map((item) => (
                    <tr key={item.id} className="border-t border-[#E3EBD6]">
                      <td className="p-2.5 font-semibold">{item.productName}</td>
                      <td className="p-2.5">{item.sourceOrderId || '-'}</td>
                      <td className="p-2.5">{item.sellerName || item.sourceType}</td>
                      <td className="p-2.5 text-right">{item.receivedQty} {item.unit}</td>
                      <td className="p-2.5 text-right">{formatCurrency(item.purchasePrice)}</td>
                      <td className="p-2.5 text-right">
                        <button
                          type="button"
                          onClick={() => openPricingModal(item)}
                          className="px-3 py-1.5 rounded-lg bg-[#094C3D] text-white font-bold cursor-pointer"
                        >
                          Set Pricing
                        </button>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {subTab === 'add' && (
        <div className="bg-white rounded-2xl border border-[#E3EBD6] p-5 max-w-3xl space-y-4">
          <div className="font-extrabold text-[#094C3D]">Add Retail Product</div>
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 text-xs">
            {[
              ['productName', 'Product Name *', 'text'],
              ['category', 'Category', 'text'],
              ['brand', 'Brand', 'text'],
              ['sku', 'SKU', 'text'],
              ['barcode', 'Barcode', 'text'],
              ['unit', 'Unit (Kg/Pc/Bag)', 'text'],
              ['purchasePrice', 'Purchase Price (₹)', 'number'],
              ['mrp', 'MRP (₹)', 'number'],
              ['sellingPrice', 'Selling Price (₹)', 'number'],
              ['gstPercentage', 'GST (%)', 'number'],
              ['openingStock', 'Opening Stock', 'number'],
              ['minStock', 'Min Stock Alert', 'number'],
              ['supplierName', 'Supplier Name', 'text'],
              ['batchNumber', 'Batch Number', 'text'],
              ['expiryDate', 'Expiry Date', 'date'],
            ].map(([k, label, type]) => (
              <div key={k}>
                <label className="block font-semibold text-[#112E32] mb-1">{label}</label>
                <input
                  type={type}
                  value={newProd[k]}
                  onChange={(e) => setNewProd((prev) => ({ ...prev, [k]: e.target.value }))}
                  className="w-full h-9 px-3 rounded-lg border border-[#CBD5E1]"
                />
              </div>
            ))}
          </div>
          <div className="flex flex-wrap gap-2 pt-2">
            <button type="button" disabled={savingProd} onClick={() => handleCreateProduct(false)} className="px-4 py-2 rounded-xl border border-[#094C3D] text-[#094C3D] text-xs font-bold cursor-pointer">
              Save Draft
            </button>
            <button type="button" disabled={savingProd} onClick={() => handleCreateProduct(true)} className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-[#094C3D] text-white text-xs font-bold cursor-pointer">
              <CheckCircle2 className="w-3.5 h-3.5" /> Save &amp; Activate
            </button>
          </div>
        </div>
      )}

      {subTab === 'bulk' && (
        <div className="bg-white rounded-2xl border border-[#E3EBD6] p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="font-extrabold text-[#094C3D]">Bulk CSV / Excel Product Upload</div>
            <button type="button" onClick={downloadTemplate} className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl border border-[#094C3D] text-[#094C3D] text-xs font-bold cursor-pointer">
              <Download className="w-3.5 h-3.5" /> Download Template
            </button>
          </div>
          <input type="file" accept=".csv" onChange={handleCsvFile} className="text-xs" />
          {csvRows.length > 0 && (
            <div className="space-y-3">
              <div className="overflow-x-auto border border-[#E3EBD6] rounded-xl">
                <table className="w-full text-xs">
                  <thead className="bg-[#E3EBD6]/60 text-[#094C3D]">
                    <tr>
                      <th className="p-2 text-left">Row</th>
                      <th className="p-2 text-left">Product</th>
                      <th className="p-2 text-left">SKU</th>
                      <th className="p-2 text-right">Stock</th>
                      <th className="p-2 text-right">Selling</th>
                      <th className="p-2 text-left">Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {csvRows.map((r) => (
                      <tr key={r._row} className="border-t border-[#E3EBD6]">
                        <td className="p-2">{r._row}</td>
                        <td className="p-2 font-semibold">{r.ProductName}</td>
                        <td className="p-2">{r.SKU}</td>
                        <td className="p-2 text-right">{r.OpeningStock}</td>
                        <td className="p-2 text-right">{r.SellingPrice || 'Pending'}</td>
                        <td className="p-2 font-bold">{r._valid ? 'Valid' : 'Invalid'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="flex justify-end">
                <button
                  type="button"
                  disabled={importingCsv}
                  onClick={handleConfirmCsvImport}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-[#094C3D] text-white text-xs font-bold cursor-pointer disabled:opacity-50"
                >
                  <CheckCircle2 className="w-3.5 h-3.5" />
                  {importingCsv ? 'Importing...' : `Confirm Import (${csvRows.filter((r) => r._valid).length})`}
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      {pricingItem && (
        <div className="fixed inset-0 z-50 bg-black/50 flex items-center justify-center p-4">
          <form onSubmit={handleActivate} className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3 text-xs">
            <div className="flex items-center justify-between">
              <h3 className="font-extrabold text-base text-[#094C3D]">Set Pricing — {pricingItem.productName}</h3>
              <button type="button" onClick={() => setPricingItem(null)} className="cursor-pointer"><X className="w-4 h-4" /></button>
            </div>
            <div className="bg-[#E3EBD6]/50 rounded-xl p-3 flex justify-between">
              <span>Purchase Price: <strong>{formatCurrency(purchasePrice)}/{pricingItem.unit}</strong></span>
              <span>Qty: <strong>{qty} {pricingItem.unit}</strong></span>
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div>
                <label className="block font-semibold mb-1">Selling Price (₹) *</label>
                <input required type="number" step="0.01" value={pricingForm.sellingPrice} onChange={(e) => setPricingForm((p) => ({ ...p, sellingPrice: e.target.value }))} className="w-full h-9 px-3 rounded-lg border border-[#CBD5E1]" />
              </div>
              <div>
                <label className="block font-semibold mb-1">MRP (₹)</label>
                <input type="number" step="0.01" value={pricingForm.mrp} onChange={(e) => setPricingForm((p) => ({ ...p, mrp: e.target.value }))} className="w-full h-9 px-3 rounded-lg border border-[#CBD5E1]" />
              </div>
              <div>
                <label className="block font-semibold mb-1">Barcode</label>
                <input value={pricingForm.barcode} onChange={(e) => setPricingForm((p) => ({ ...p, barcode: e.target.value }))} className="w-full h-9 px-3 rounded-lg border border-[#CBD5E1]" />
              </div>
              <div>
                <label className="block font-semibold mb-1">GST (%)</label>
                <input type="number" step="0.01" value={pricingForm.gstPercentage} onChange={(e) => setPricingForm((p) => ({ ...p, gstPercentage: e.target.value }))} className="w-full h-9 px-3 rounded-lg border border-[#CBD5E1]" />
              </div>
            </div>
            <div className="grid grid-cols-2 gap-2 bg-[#F5F7F6] rounded-xl p-3">
              <div>Profit / Unit: <strong>{formatCurrency(unitProfit)}</strong></div>
              <div>Markup: <strong>{markupPct.toFixed(2)}%</strong></div>
              <div>Gross Margin: <strong>{grossMarginPct.toFixed(2)}%</strong></div>
              <div>Est. Profit: <strong>{formatCurrency(potentialProfit)}</strong></div>
            </div>
            <div className="flex justify-end gap-2 pt-2">
              <button type="button" onClick={() => setPricingItem(null)} className="px-4 py-2 rounded-xl border border-[#CBD5E1] font-bold cursor-pointer">Cancel</button>
              <button type="submit" disabled={activating} className="px-4 py-2 rounded-xl bg-[#094C3D] text-white font-bold cursor-pointer">
                {activating ? 'Activating...' : 'Save & Activate'}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
