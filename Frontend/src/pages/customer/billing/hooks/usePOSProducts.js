import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { loadPosMarketplaceCatalog } from '../services/posService';
import { inferProductType } from '../utils/billingCalculator';

const EMPTY_ARRAY = [];

export function usePOSProducts(initialProducts = EMPTY_ARRAY, initialCategories = EMPTY_ARRAY) {
  const [products, setProducts] = useState(initialProducts);
  const [categories, setCategories] = useState(initialCategories);
  const [loading, setLoading] = useState(initialProducts.length === 0);
  const [error, setError] = useState('');
  const hasLoadedRef = useRef(false);

  const [searchQuery, setSearchQuery] = useState('');
  const [barcodeInput, setBarcodeInput] = useState('');
  const [productType, setProductType] = useState('All'); // All | Raw | Finished
  const [selectedCategory, setSelectedCategory] = useState('All');
  const [sellerFilter, setSellerFilter] = useState('All'); // All | Farmer | Vendor | Middleman

  const refreshCatalog = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const data = await loadPosMarketplaceCatalog();
      if (Array.isArray(data.products)) setProducts(data.products);
      if (Array.isArray(data.categories) && data.categories.length > 0) {
        setCategories(data.categories);
      }
    } catch (err) {
      setError(err?.message || 'Failed to load marketplace products.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (initialProducts.length === 0) {
      if (!hasLoadedRef.current) {
        hasLoadedRef.current = true;
        refreshCatalog();
      }
    } else {
      setProducts(initialProducts);
    }
  }, [initialProducts, refreshCatalog]);

  useEffect(() => {
    if (initialCategories.length > 0) {
      setCategories(initialCategories);
    }
  }, [initialCategories]);

  const distinctCategories = useMemo(() => {
    const set = new Set();
    categories.forEach((c) => {
      const name = typeof c === 'string' ? c : c?.name;
      if (name) set.add(name);
    });
    products.forEach((p) => {
      if (p?.category) set.add(p.category);
    });
    return ['All', ...Array.from(set).sort()];
  }, [categories, products]);

  const filteredProducts = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    return products.filter((p) => {
      const pType = inferProductType(p);
      if (productType !== 'All' && pType !== productType) return false;
      if (sellerFilter !== 'All' && (p.sellerType || 'Vendor') !== sellerFilter) return false;
      if (selectedCategory !== 'All' && p.category !== selectedCategory) return false;
      if (q) {
        const hay = [p.name, p.category, p.batchCode, p.sellerName, p.sellerType, String(p.id)]
          .filter(Boolean)
          .join(' ')
          .toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [products, productType, sellerFilter, selectedCategory, searchQuery]);

  const findProductByBarcode = useCallback(
    (code) => {
      const clean = String(code || '').trim().toLowerCase();
      if (!clean) return null;
      return (
        products.find(
          (p) =>
            String(p.batchCode || '').toLowerCase() === clean ||
            String(p.id || '').toLowerCase() === clean ||
            String(p.productKey || '').toLowerCase() === clean ||
            String(p.name || '').toLowerCase() === clean
        ) || null
      );
    },
    [products]
  );

  return {
    products,
    filteredProducts,
    distinctCategories,
    loading,
    error,
    searchQuery,
    setSearchQuery,
    barcodeInput,
    setBarcodeInput,
    productType,
    setProductType,
    selectedCategory,
    setSelectedCategory,
    sellerFilter,
    setSellerFilter,
    refreshCatalog,
    findProductByBarcode,
  };
}
