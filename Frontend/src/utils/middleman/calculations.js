/**
 * Core Financial and Inventory Calculation Utilities for Middleman Portal
 * Strictly adheres to enterprise business logic & FIFO cost accounting.
 */

/**
 * Calculate Purchase Subtotal & Total Amount
 * @param {Object} params - { quantity, rate, transportation, loading, otherCharges }
 */
export const calculatePurchaseTotals = ({
  quantity = 0,
  rate = 0,
  transportation = 0,
  loading = 0,
  otherCharges = 0,
}) => {
  const qty = Math.max(0, Number(quantity) || 0);
  const price = Math.max(0, Number(rate) || 0);
  const trans = Math.max(0, Number(transportation) || 0);
  const load = Math.max(0, Number(loading) || 0);
  const other = Math.max(0, Number(otherCharges) || 0);

  const subtotal = Math.round(qty * price * 100) / 100;
  const additionalCharges = Math.round((trans + load + other) * 100) / 100;
  const totalAmount = Math.round((subtotal + additionalCharges) * 100) / 100;

  // Average landed cost per unit including all direct purchase charges
  const averageCostPerUnit = qty > 0 ? Math.round((totalAmount / qty) * 100) / 100 : price;

  return {
    subtotal,
    transportation: trans,
    loading: load,
    otherCharges: other,
    additionalCharges,
    totalAmount,
    averageCostPerUnit,
  };
};

/**
 * Calculate Vendor Sale Subtotal & Total Amount
 * @param {Object} params - { quantity, rate, transportation, otherCharges }
 */
export const calculateVendorSaleTotals = ({
  quantity = 0,
  rate = 0,
  transportation = 0,
  otherCharges = 0,
}) => {
  const qty = Math.max(0, Number(quantity) || 0);
  const price = Math.max(0, Number(rate) || 0);
  const trans = Math.max(0, Number(transportation) || 0);
  const other = Math.max(0, Number(otherCharges) || 0);

  const subtotal = Math.round(qty * price * 100) / 100;
  const additionalCharges = Math.round((trans + other) * 100) / 100;
  const totalAmount = Math.round((subtotal + additionalCharges) * 100) / 100;

  return {
    subtotal,
    transportation: trans,
    otherCharges: other,
    additionalCharges,
    totalAmount,
  };
};

/**
 * Calculate Customer Sale Subtotal & Final Amount
 * @param {Object} params - { quantity, price, deliveryCharges }
 */
export const calculateCustomerSaleTotals = ({
  quantity = 0,
  price = 0,
  deliveryCharges = 0,
}) => {
  const qty = Math.max(0, Number(quantity) || 0);
  const rate = Math.max(0, Number(price) || 0);
  const delivery = Math.max(0, Number(deliveryCharges) || 0);

  const subtotal = Math.round(qty * rate * 100) / 100;
  const finalAmount = Math.round((subtotal + delivery) * 100) / 100;

  return {
    subtotal,
    deliveryCharges: delivery,
    finalAmount,
  };
};

/**
 * FIFO Inventory Allocation and Cost of Goods Sold (COGS) Calculator
 * Consumes available batches in chronological order (FIFO)
 * @param {Array} batches - List of available inventory batches for a specific crop
 * @param {number} requestedQuantity
 * @returns {Object} { allocatedBatches, cogs, totalAllocated, remainingUnfilled }
 */
export const allocateInventoryFIFO = (batches = [], requestedQuantity = 0) => {
  let remainingToFulfill = Math.max(0, Number(requestedQuantity) || 0);
  let totalCogs = 0;
  let totalAllocated = 0;
  const allocatedBatches = [];

  // Sort batches by purchase date ascending (FIFO)
  const sortedBatches = [...batches]
    .filter((b) => (b.availableQuantity || 0) > 0)
    .sort((a, b) => new Date(a.purchaseDate) - new Date(b.purchaseDate));

  for (const batch of sortedBatches) {
    if (remainingToFulfill <= 0) break;

    const available = batch.availableQuantity || 0;
    const take = Math.min(available, remainingToFulfill);
    const avgCost = Number(batch.averageCost) || Number(batch.purchaseRate) || 0;
    const batchCogs = Math.round(take * avgCost * 100) / 100;

    allocatedBatches.push({
      stockId: batch.stockId,
      cropName: batch.cropName,
      variety: batch.variety,
      allocatedQuantity: take,
      averageCost: avgCost,
      cogs: batchCogs,
    });

    totalCogs += batchCogs;
    totalAllocated += take;
    remainingToFulfill -= take;
  }

  return {
    allocatedBatches,
    cogs: Math.round(totalCogs * 100) / 100,
    totalAllocated,
    remainingUnfilled: Math.max(0, remainingToFulfill),
  };
};

export const deriveInventoryFromSales = (batches = [], sales = []) => {
  const normalizedBatches = batches.map((batch, index) => {
    const purchasedQuantity = Math.max(
      0,
      Number(
        batch.purchasedQuantity ??
          (Number(batch.availableQuantity) || 0) + (Number(batch.soldQuantity) || 0)
      ) || 0
    );

    return {
      ...batch,
      inventoryKey: String(batch.id ?? batch.stockId ?? index),
      purchasedQuantity,
    };
  });

  const remainingByBatch = new Map(
    normalizedBatches.map((batch) => [batch.inventoryKey, batch.purchasedQuantity])
  );
  const excludedStatuses = new Set([
    'draft',
    'rejected',
    'cancelled',
    'canceled',
    'expired',
    'void',
  ]);
  const eligibleSales = sales
    .filter((sale) => {
      const statuses = [sale.otpStatus, sale.status]
        .filter(Boolean)
        .map((status) => String(status).trim().toLowerCase());

      return (
        Number(sale.quantity) > 0 &&
        Boolean(String(sale.cropName || '').trim()) &&
        !statuses.some((status) => excludedStatuses.has(status))
      );
    })
    .sort((a, b) => {
      const aDate = Date.parse(a.salesDate || a.saleDate || a.createdAt || '') || 0;
      const bDate = Date.parse(b.salesDate || b.saleDate || b.createdAt || '') || 0;
      return aDate - bDate || String(a.saleId || a.id || '').localeCompare(String(b.saleId || b.id || ''));
    });

  for (const sale of eligibleSales) {
    const cropName = String(sale.cropName).trim().toLowerCase();
    const cropBatches = normalizedBatches
      .filter((batch) => String(batch.cropName || '').trim().toLowerCase() === cropName)
      .map((batch) => ({
        ...batch,
        stockId: batch.inventoryKey,
        availableQuantity: remainingByBatch.get(batch.inventoryKey) || 0,
      }));
    const { allocatedBatches } = allocateInventoryFIFO(cropBatches, sale.quantity);

    for (const allocation of allocatedBatches) {
      const remaining = remainingByBatch.get(allocation.stockId) || 0;
      remainingByBatch.set(
        allocation.stockId,
        Math.max(0, remaining - allocation.allocatedQuantity)
      );
    }
  }

  return normalizedBatches.map((batch) => {
    const availableQuantity = remainingByBatch.get(batch.inventoryKey) || 0;
    const soldQuantity = batch.purchasedQuantity - availableQuantity;
    const minimumThreshold = Number(batch.minimumThreshold) || 10;
    const status =
      availableQuantity <= 0
        ? 'Exhausted'
        : availableQuantity <= minimumThreshold
          ? 'Low Stock'
          : 'In Stock';
    const { inventoryKey: _inventoryKey, ...result } = batch;

    return { ...result, soldQuantity, availableQuantity, status };
  });
};

export const calculateFifoCogs = (batches = [], confirmedSales = []) => {
  const normalizedBatches = batches.map((batch, index) => {
    const purchasedQuantity = Math.max(
      0,
      Number(
        batch.purchasedQuantity ??
          (Number(batch.availableQuantity) + Number(batch.soldQuantity))
      ) || 0
    );
    const purchaseRate = Number(batch.purchaseRate) || 0;
    const allocatedCharges = Number(batch.allocatedCharges) || 0;
    const averageCost =
      Number(batch.averageCost) ||
      (purchasedQuantity > 0
        ? (purchasedQuantity * purchaseRate + allocatedCharges) / purchasedQuantity
        : purchaseRate);

    return {
      ...batch,
      inventoryKey: String(batch.id ?? batch.stockId ?? index),
      purchasedQuantity,
      averageCost: Math.max(0, averageCost),
    };
  });
  const remainingByBatch = new Map(
    normalizedBatches.map((batch) => [batch.inventoryKey, batch.purchasedQuantity])
  );
  const salesInOrder = confirmedSales
    .map((sale, index) => ({ sale, index }))
    .filter(({ sale }) => Number(sale.quantity) > 0 && String(sale.cropName || '').trim())
    .sort((a, b) => {
      const aDate = Date.parse(
        a.sale.salesDate || a.sale.saleDate || a.sale.createdAt || ''
      ) || 0;
      const bDate = Date.parse(
        b.sale.salesDate || b.sale.saleDate || b.sale.createdAt || ''
      ) || 0;
      return (
        aDate - bDate ||
        String(a.sale.saleId || a.sale.id || a.index).localeCompare(
          String(b.sale.saleId || b.sale.id || b.index)
        )
      );
    });

  let totalCogs = 0;
  let unallocatedQuantity = 0;
  let unpricedQuantity = 0;

  for (const { sale } of salesInOrder) {
    const cropName = String(sale.cropName).trim().toLowerCase();
    const saleDate = Date.parse(
      sale.salesDate || sale.saleDate || sale.createdAt || ''
    );
    const availableBatches = normalizedBatches
      .filter((batch) => {
        const batchDate = Date.parse(batch.purchaseDate || '');
        return (
          String(batch.cropName || '').trim().toLowerCase() === cropName &&
          (!Number.isFinite(saleDate) ||
            !Number.isFinite(batchDate) ||
            batchDate <= saleDate)
        );
      })
      .map((batch) => ({
        ...batch,
        stockId: batch.inventoryKey,
        availableQuantity: remainingByBatch.get(batch.inventoryKey) || 0,
      }));
    const allocation = allocateInventoryFIFO(availableBatches, sale.quantity);

    totalCogs += allocation.cogs;
    unallocatedQuantity += allocation.remainingUnfilled;
    for (const item of allocation.allocatedBatches) {
      if (item.averageCost <= 0) {
        unpricedQuantity += item.allocatedQuantity;
      }
      remainingByBatch.set(
        item.stockId,
        Math.max(
          0,
          (remainingByBatch.get(item.stockId) || 0) - item.allocatedQuantity
        )
      );
    }
  }

  return {
    cogs: Math.round(totalCogs * 100) / 100,
    unallocatedQuantity,
    unpricedQuantity,
  };
};

/**
 * Calculate gross profit from confirmed sales and allocated cost of goods sold.
 * Gross Profit = Total Confirmed Sales - Cost of Goods Sold
 */
export const calculateGrossProfit = (salesValue = 0, cogs = 0) => {
  const sales = Number(salesValue) || 0;
  const cost = Number(cogs) || 0;
  const grossProfit = Math.round((sales - cost) * 100) / 100;
  const marginPercentage = sales > 0 ? Math.round((grossProfit / sales) * 1000) / 10 : 0;

  return {
    salesValue: sales,
    cogs: cost,
    grossProfit,
    marginPercentage,
  };
};

/**
 * Calculate Receivables, Payables, and Net Outstanding Balance
 */
export const calculateOutstandingPosition = (receivables = 0, payables = 0) => {
  const recv = Math.max(0, Number(receivables) || 0);
  const pay = Math.max(0, Number(payables) || 0);
  const netOutstanding = Math.round((recv - pay) * 100) / 100;

  return {
    expectedReceivables: recv,
    expectedPayables: pay,
    netOutstanding,
  };
};

