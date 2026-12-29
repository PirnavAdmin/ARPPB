import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { toast } from 'sonner';
import {
  getMinNativeQuantity,
  isWeightUnit,
  validatePosQuantity,
} from '../utils/quantityCalculator';
import { calculatePosBillSummary } from '../utils/billingCalculator';
import { loadPosPaymentOptions, submitPosCheckout } from '../services/posService';
import {
  CUSTOMER_PAYMENT_METHODS,
  validateUtrForMethod,
} from '../../../../services/customer/customerPaymentService';

export function usePOSBilling({ profile, onOrdersCreated }) {
  const [billItems, setBillItems] = useState([]);
  const [paymentMethod, setPaymentMethod] = useState(CUSTOMER_PAYMENT_METHODS.COD);
  const [paymentMode, setPaymentMode] = useState('Full'); // Full | Partial
  const [paidAmountInput, setPaidAmountInput] = useState('');
  const [transactionReference, setTransactionReference] = useState('');
  const [selectedAddressId, setSelectedAddressId] = useState('');

  const [paymentOptions, setPaymentOptions] = useState({
    vendors: {},
    farmers: {},
    middlemen: {},
    errorMessage: '',
  });
  const [paymentOptionsLoading, setPaymentOptionsLoading] = useState(false);

  const [submitting, setSubmitting] = useState(false);
  const [billError, setBillError] = useState('');
  const [generatedInvoiceOrder, setGeneratedInvoiceOrder] = useState(null);
  const idempotencyKeyRef = useRef('');

  const billRefNumber = useMemo(
    () => `POS-${new Date().toISOString().slice(0, 10).replace(/-/g, '')}`,
    []
  );

  // Set default delivery address
  useEffect(() => {
    const addresses = profile?.deliveryAddresses || [];
    if (!selectedAddressId && addresses.length > 0) {
      const def = addresses.find((a) => a.isDefault) || addresses[0];
      setSelectedAddressId(def.id);
    }
  }, [profile?.deliveryAddresses, selectedAddressId]);

  const selectedAddressObj = useMemo(() => {
    const addresses = profile?.deliveryAddresses || [];
    return addresses.find((a) => String(a.id) === String(selectedAddressId)) || addresses[0] || null;
  }, [profile?.deliveryAddresses, selectedAddressId]);

  const sellerTypesPresent = useMemo(() => {
    return Array.from(new Set(billItems.map((i) => i.sellerType || 'Vendor')));
  }, [billItems]);

  const isMixedSellerTypes = sellerTypesPresent.length > 1;

  // Load authorized seller payment options whenever bill items change
  useEffect(() => {
    if (billItems.length === 0) {
      setPaymentOptions({ vendors: {}, farmers: {}, middlemen: {}, errorMessage: '' });
      return;
    }
    let cancelled = false;
    setPaymentOptionsLoading(true);
    loadPosPaymentOptions(billItems)
      .then((res) => {
        if (!cancelled && res) {
          setPaymentOptions({
            vendors: res.vendors || {},
            farmers: res.farmers || {},
            middlemen: res.middlemen || {},
            errorMessage: res.errorMessage || '',
          });
        }
      })
      .catch(() => {
        if (!cancelled) {
          setPaymentOptions({ vendors: {}, farmers: {}, middlemen: {}, errorMessage: '' });
        }
      })
      .finally(() => {
        if (!cancelled) setPaymentOptionsLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [billItems]);

  useEffect(() => {
    if (isMixedSellerTypes && paymentMethod !== CUSTOMER_PAYMENT_METHODS.COD) {
      setPaymentMethod(CUSTOMER_PAYMENT_METHODS.COD);
      setPaymentMode('Full');
    }
  }, [isMixedSellerTypes, paymentMethod]);

  const activeSellerPaymentInfo = useMemo(() => {
    if (billItems.length === 0 || isMixedSellerTypes) return null;
    const first = billItems[0];
    const sType = first.sellerType || 'Vendor';
    if (sType === 'Vendor') {
      return paymentOptions.vendors?.[String(first.vendorId ?? first.sellerId)] || null;
    }
    if (sType === 'Farmer') {
      return paymentOptions.farmers?.[String(first.sellerId)] || null;
    }
    return paymentOptions.middlemen?.[String(first.middlemanUserId ?? first.sellerId)] || null;
  }, [billItems, isMixedSellerTypes, paymentOptions]);

  const summary = useMemo(
    () =>
      calculatePosBillSummary(billItems, {
        paidAmountInput: paymentMethod === CUSTOMER_PAYMENT_METHODS.COD ? null : paidAmountInput,
        paymentMode: paymentMethod === CUSTOMER_PAYMENT_METHODS.COD ? 'Full' : paymentMode,
      }),
    [billItems, paidAmountInput, paymentMode, paymentMethod]
  );

  const addProductToBill = useCallback((product, requestedNativeQty = null) => {
    if (!product || Number(product.availableQuantity) <= 0) {
      toast.error('This product is out of stock.');
      return false;
    }

    const defaultQty =
      requestedNativeQty !== null
        ? Number(requestedNativeQty)
        : isWeightUnit(product.unit)
        ? Math.min(Number(product.availableQuantity), Math.max(getMinNativeQuantity(product.unit), 1))
        : 1;

    const check = validatePosQuantity(defaultQty, product);
    if (!check.valid) {
      toast.error(check.error);
      return false;
    }

    idempotencyKeyRef.current = '';
    setBillError('');
    setBillItems((prev) => {
      const idx = prev.findIndex((i) => i.productKey === product.productKey);
      if (idx >= 0) {
        const existing = prev[idx];
        const nextQty = Number(existing.nativeQuantity) + defaultQty;
        const nextCheck = validatePosQuantity(nextQty, product);
        if (!nextCheck.valid) {
          toast.error(nextCheck.error);
          return prev;
        }
        const updated = [...prev];
        updated[idx] = { ...existing, nativeQuantity: nextQty };
        return updated;
      }
      return [...prev, { ...product, nativeQuantity: defaultQty }];
    });
    return true;
  }, []);

  const updateItemQuantity = useCallback((productKey, newNativeQty) => {
    idempotencyKeyRef.current = '';
    setBillError('');
    setBillItems((prev) =>
      prev.map((item) => {
        if (item.productKey !== productKey) return item;
        const check = validatePosQuantity(newNativeQty, item);
        if (!check.valid) {
          return { ...item, nativeQuantity: newNativeQty, qtyError: check.error };
        }
        return { ...item, nativeQuantity: newNativeQty, qtyError: '' };
      })
    );
  }, []);

  const removeItem = useCallback((productKey) => {
    idempotencyKeyRef.current = '';
    setBillError('');
    setBillItems((prev) => prev.filter((i) => i.productKey !== productKey));
  }, []);

  const clearBill = useCallback(() => {
    idempotencyKeyRef.current = '';
    setBillItems([]);
    setBillError('');
    setTransactionReference('');
    setPaidAmountInput('');
    setPaymentMode('Full');
    setPaymentMethod(CUSTOMER_PAYMENT_METHODS.COD);
  }, []);

  const submitBill = useCallback(async () => {
    if (billItems.length === 0) {
      setBillError('Add at least one product to the bill before generating.');
      return null;
    }

    for (const item of billItems) {
      const check = validatePosQuantity(item.nativeQuantity, item);
      if (!check.valid) {
        setBillError(`${item.name}: ${check.error}`);
        toast.error(`${item.name}: ${check.error}`);
        return null;
      }
    }

    if (paymentMethod !== CUSTOMER_PAYMENT_METHODS.COD) {
      const utrCheck = validateUtrForMethod(transactionReference, paymentMethod);
      if (!utrCheck.isValid) {
        setBillError(utrCheck.error);
        toast.error(utrCheck.error);
        return null;
      }
      if (paymentMode === 'Partial') {
        const amt = Number(paidAmountInput);
        if (!Number.isFinite(amt) || amt <= 0 || amt >= summary.grandTotal) {
          const msg = `Enter a partial payment amount between ₹1 and ₹${(summary.grandTotal - 0.01).toFixed(2)}.`;
          setBillError(msg);
          toast.error(msg);
          return null;
        }
      }
    }

    if (!idempotencyKeyRef.current) {
      idempotencyKeyRef.current =
        typeof crypto !== 'undefined' && crypto.randomUUID
          ? crypto.randomUUID()
          : `POS-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    }

    setSubmitting(true);
    setBillError('');
    try {
      const data = await submitPosCheckout({
        items: billItems,
        deliveryAddressObj: selectedAddressObj,
        profile,
        paymentMethod,
        paymentMode,
        paymentAmount: paymentMode === 'Partial' ? Number(paidAmountInput) : null,
        transactionReference,
        idempotencyKey: idempotencyKeyRef.current,
      });

      const createdOrders = Array.isArray(data?.orders) ? data.orders : [];
      toast.success(
        `Bill generated! ${createdOrders.length || 1} order(s) created successfully.`
      );
      idempotencyKeyRef.current = '';
      clearBill();
      const refreshedOrders = await onOrdersCreated?.();
      if (createdOrders.length > 0) {
        const firstCode = createdOrders[0].orderId || createdOrders[0].orderCode;
        const matched =
          (Array.isArray(refreshedOrders) &&
            refreshedOrders.find((o) => o.orderId === firstCode || o.id === createdOrders[0].id)) ||
          createdOrders[0];
        setGeneratedInvoiceOrder(matched);
      }
      return data;
    } catch (err) {
      const msg = err?.message || 'Failed to generate bill.';
      setBillError(msg);
      toast.error(msg);
      return null;
    } finally {
      setSubmitting(false);
    }
  }, [
    billItems,
    paymentMethod,
    paymentMode,
    paidAmountInput,
    transactionReference,
    summary.grandTotal,
    selectedAddressObj,
    profile,
    clearBill,
    onOrdersCreated,
  ]);

  return {
    billRefNumber,
    billItems,
    summary,
    paymentMethod,
    setPaymentMethod,
    paymentMode,
    setPaymentMode,
    paidAmountInput,
    setPaidAmountInput,
    transactionReference,
    setTransactionReference,
    selectedAddressId,
    setSelectedAddressId,
    paymentOptionsLoading,
    activeSellerPaymentInfo,
    isMixedSellerTypes,
    submitting,
    billError,
    generatedInvoiceOrder,
    setGeneratedInvoiceOrder,
    addProductToBill,
    updateItemQuantity,
    removeItem,
    clearBill,
    submitBill,
  };
}
