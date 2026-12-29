/**
 * POS Service Layer
 * Reuses existing authorized Customer Marketplace, Cart, Checkout, and Payment APIs.
 */

import {
  fetchMarketplaceCategories,
  fetchMarketplaceProducts,
} from '../../../../services/customer/customerMarketplaceService';
import { fetchCustomerCartPaymentOptions } from '../../../../services/customer/customerPaymentService';
import {
  addToCustomerCartApi,
  checkoutUnifiedCustomerCart,
  fetchCustomerCart,
} from '../../../../services/customer/customerCartService';
import customerFarmerCartService from '../../../../services/customer/customerFarmerCartService';
import {
  mapBackendCategoryToUiCategory,
  mapBackendProductToUiProduct,
} from '../../data/customerDtoAdapter';

export async function loadPosMarketplaceCatalog() {
  const catsPromise = fetchMarketplaceCategories();

  const allRawItems = [];
  let page = 1;
  let totalCount = Infinity;
  const maxPages = 20;

  while (page <= maxPages && allRawItems.length < totalCount) {
    const res = await fetchMarketplaceProducts({ page, pageSize: 50 });
    const items = Array.isArray(res?.items) ? res.items : [];
    const reportedTotal = Number(res?.totalCount);
    if (Number.isFinite(reportedTotal) && reportedTotal >= 0) {
      totalCount = reportedTotal;
    }
    if (items.length === 0) break;
    allRawItems.push(...items);
    if (items.length < 50) break;
    page += 1;
  }

  const catsRes = await catsPromise;

  const categories = Array.isArray(catsRes)
    ? catsRes.map(mapBackendCategoryToUiCategory).filter(Boolean)
    : [];

  const products = allRawItems.map(mapBackendProductToUiProduct).filter(Boolean);

  return { categories, products };
}

export async function loadPosPaymentOptions(items = []) {
  const vendorIds = [];
  const farmerIds = [];
  const middlemanIds = [];

  items.forEach((item) => {
    const sType = item.sellerType || 'Vendor';
    if (sType === 'Vendor') {
      const id = Number(item.vendorId ?? item.sellerId);
      if (Number.isFinite(id) && id > 0) vendorIds.push(id);
    } else if (sType === 'Farmer') {
      const id = Number(item.sellerId);
      if (Number.isFinite(id) && id > 0) farmerIds.push(id);
    } else if (sType === 'Middleman') {
      const id = Number(item.middlemanUserId ?? item.sellerId);
      if (Number.isFinite(id) && id > 0) middlemanIds.push(id);
    }
  });

  return fetchCustomerCartPaymentOptions(vendorIds, farmerIds, middlemanIds);
}

/**
 * Checks if the customer's regular My Cart already has Vendor or Farmer items so POS
 * never accidentally checks out or overwrites the regular shopping cart.
 */
export async function checkExistingShoppingCartConflict(items = []) {
  const needsVendorCart = items.some((i) => i.sellerType === 'Vendor');
  const needsFarmerCart = items.some((i) => i.sellerType === 'Farmer');
  if (!needsVendorCart && !needsFarmerCart) return { hasConflict: false, message: '' };

  const [vendorCart, farmerCart] = await Promise.all([
    needsVendorCart ? fetchCustomerCart().catch(() => null) : Promise.resolve(null),
    needsFarmerCart ? customerFarmerCartService.getFarmerCart().catch(() => null) : Promise.resolve(null),
  ]);

  const vCount = Array.isArray(vendorCart?.items) ? vendorCart.items.length : 0;
  const fCount = Array.isArray(farmerCart?.data?.items) ? farmerCart.data.items.length : 0;

  if (vCount > 0 || fCount > 0) {
    return {
      hasConflict: true,
      message:
        'Your regular My Cart currently contains pending items. Please complete or clear My Cart before billing Vendor/Farmer products via Direct POS so your shopping cart is not affected.',
    };
  }
  return { hasConflict: false, message: '' };
}

/**
 * Executes Direct POS Checkout through existing authorized /api/v1/customer/checkout.
 */
export async function submitPosCheckout({
  items = [],
  deliveryAddressObj = null,
  profile = {},
  paymentMethod = 'COD',
  paymentMode = 'Full',
  paymentAmount = null,
  transactionReference = '',
  idempotencyKey = '',
  notes = 'Direct POS Billing',
}) {
  const vendorItems = items.filter((i) => i.sellerType === 'Vendor');
  const farmerItems = items.filter((i) => i.sellerType === 'Farmer');
  const middlemanItems = items.filter((i) => i.sellerType === 'Middleman');

  const conflict = await checkExistingShoppingCartConflict(items);
  if (conflict.hasConflict) {
    throw new Error(conflict.message);
  }

  for (const item of vendorItems) {
    await addToCustomerCartApi(
      Number(item.sellerProductId ?? item.id),
      Number(item.nativeQuantity)
    );
  }

  for (const item of farmerItems) {
    await customerFarmerCartService.addFarmerCartItem(
      Number(item.sellerProductId ?? item.id),
      Number(item.nativeQuantity)
    );
  }

  const formattedAddress = deliveryAddressObj
    ? `${deliveryAddressObj.addressLine || ''}, ${deliveryAddressObj.district || ''}, ${deliveryAddressObj.state || ''} - ${deliveryAddressObj.pinCode || ''}`.replace(/^[\s,]+|[\s,]+$/g, '')
    : `${profile.address || ''}, ${profile.district || ''}, ${profile.state || ''} - ${profile.pinCode || ''}`.replace(/^[\s,]+|[\s,]+$/g, '');

  const sellerTypesCount = [vendorItems.length > 0, farmerItems.length > 0, middlemanItems.length > 0].filter(Boolean).length;
  const isMixed = sellerTypesCount > 1;
  const effectiveMethod = isMixed ? 'COD' : paymentMethod;

  // Build per-seller payment instructions
  const sellerMap = new Map();
  items.forEach((item) => {
    const sId = Number(item.vendorId ?? item.middlemanUserId ?? item.sellerId);
    const key = `${item.sellerType}:${sId}`;
    if (!sellerMap.has(key)) {
      sellerMap.set(key, {
        vendorId: Number.isFinite(sId) && sId > 0 ? sId : null,
        sellerName: item.sellerName || null,
        paymentMode: effectiveMethod === 'COD' ? 'Full' : paymentMode,
        paymentMethod: effectiveMethod,
        paymentAmount:
          effectiveMethod !== 'COD' && paymentMode === 'Partial' && paymentAmount > 0
            ? Number(paymentAmount)
            : null,
        transactionReference: effectiveMethod !== 'COD' && transactionReference ? transactionReference.trim() : null,
      });
    }
  });

  const payload = {
    deliveryAddressId: typeof deliveryAddressObj?.id === 'number' ? deliveryAddressObj.id : null,
    deliveryAddress: formattedAddress,
    notes,
    paymentTerms: effectiveMethod === 'COD' ? 'Cash on Delivery' : 'Per-Vendor Manual Payment',
    idempotencyKey,
    vendorPayments: Array.from(sellerMap.values()),
    ...(middlemanItems.length > 0
      ? {
          middlemanItems: middlemanItems.map((item) => ({
            middlemanInventoryId: Number(item.middlemanInventoryId ?? item.sellerProductId ?? item.id),
            quantity: Number(item.nativeQuantity),
          })),
        }
      : {}),
  };

  const res = await checkoutUnifiedCustomerCart(payload);
  if (res && res.success === false) {
    throw new Error(res.message || 'POS billing checkout failed.');
  }
  return res?.data || res;
}
