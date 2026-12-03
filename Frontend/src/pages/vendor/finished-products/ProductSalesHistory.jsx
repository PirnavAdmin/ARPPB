import VendorDataTable from '../VendorDataTable';
import VendorStatusBadge from '../VendorStatusBadge';
import { formatCurrency, formatNumber } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

export function ProductSalesHistory({ product, sales = [] }) {
  if (!product) return null;

  const targetName = String(product?.productName || '').trim().toLowerCase();
  const productSales = sales
    .map((s) => {
      const items = Array.isArray(s.items) ? s.items : [];
      const matchedItem = items.find(
        (it) =>
          it.productId === product?.id ||
          (product?.rawId && String(it.productId) === String(product.rawId)) ||
          (product?.productId && it.productId === product.productId) ||
          (targetName &&
            String(it.productName || it.product || '').trim().toLowerCase() === targetName)
      );
      const directMatch =
        s.productId === product?.id ||
        (product?.rawId && String(s.productId) === String(product.rawId)) ||
        (product?.productId && s.productId === product.productId) ||
        (targetName && String(s.product || s.productName || '').trim().toLowerCase() === targetName);

      if (!matchedItem && !directMatch) return null;

      return {
        ...s,
        batchNumber: matchedItem?.batchNumber || s.batchNumber || 'Standard',
        quantity: matchedItem ? (matchedItem.sellingQuantity ?? matchedItem.quantity ?? s.quantity) : s.quantity,
        unit: matchedItem?.unit || s.unit,
        unitPrice: matchedItem?.pricePerUnit ?? s.unitPrice,
        totalAmount: matchedItem?.subtotal ?? s.totalAmount,
      };
    })
    .filter(Boolean);

  const columns = [
    {
      key: 'id',
      header: 'Sales ID',
      render: (row) => <span className="font-mono font-bold text-brand-primary">{row.id}</span>,
    },
    {
      key: 'orderId',
      header: 'Order ID',
      render: (row) => <span className="font-mono text-xs">{row.orderId}</span>,
    },
    {
      key: 'salesDate',
      header: 'Sales Date',
      render: (row) => formatDate(row.salesDate),
    },
    {
      key: 'customerName',
      header: 'Customer Name',
    },
    {
      key: 'batchNumber',
      header: 'Batch Reference',
      render: (row) => <span className="font-mono text-xs">{row.batchNumber}</span>,
    },
    {
      key: 'quantity',
      header: 'Quantity Sold',
      align: 'right',
      render: (row) => `${formatNumber(row.quantity)} ${row.unit}`,
    },
    {
      key: 'unitPrice',
      header: 'Selling Price',
      align: 'right',
      render: (row) => formatCurrency(row.unitPrice),
    },
    {
      key: 'totalAmount',
      header: 'Total Invoice Value',
      align: 'right',
      render: (row) => (
        <span className="font-bold text-brand-primary">{formatCurrency(row.totalAmount)}</span>
      ),
    },
    {
      key: 'salesStatus',
      header: 'Status',
      render: (row) => <VendorStatusBadge status={row.salesStatus} size="xs" />,
    },
  ];

  return (
    <VendorDataTable
      columns={columns}
      data={productSales}
      initialPageSize={5}
      emptyTitle="No sales recorded for this finished product yet"
    />
  );
}

export default ProductSalesHistory;

