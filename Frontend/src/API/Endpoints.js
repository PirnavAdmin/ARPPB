// Endpoints.js
// ARPPB - Frontend API endpoint configuration

export const API_BASE_URL = (
  import.meta.env?.VITE_API_BASE_URL ||
  "https://siesta-studied-hyphen.ngrok-free.dev"
).replace(/\/+$/, "");

// Helper to define an endpoint that works both as an { method, path } descriptor,
// a callable path-param function (e.g. getById(123)), and an Axios-compatible URL string.
export const endpoint = (method, path) => {
  const fn = function (...args) {
    if (args.length === 0) return fn;
    let newPath = path;
    if (args.length === 1 && typeof args[0] !== "object") {
      newPath = newPath.replace(/{[^}]+}/, args[0]);
    } else if (typeof args[0] === "object" && args[0] !== null) {
      for (const [k, v] of Object.entries(args[0])) {
        newPath = newPath.replace(new RegExp(`{${k}}`, "g"), v);
      }
    } else {
      for (const arg of args) {
        newPath = newPath.replace(/{[^}]+}/, arg);
      }
    }
    return endpoint(method, newPath);
  };

  fn.method = method;
  fn.path = path;
  fn.toString = () => path;
  fn.valueOf = () => path;
  fn[Symbol.toPrimitive] = (hint) => (hint === "number" ? NaN : path);

  return fn;
};

export const FARMER_CROPS = {
  BASE: "/api/v1/farmer/crops",
  OPTIONS: "/api/v1/farmer/crops/options",
  BY_ID: (id) => `/api/v1/farmer/crops/${id}`,
  ADD_STOCK: (id) => `/api/v1/farmer/crops/${id}/add-stock`,
};

export const FARMER_MY_SALES = {
  SUMMARY: "/api/v1/farmer/my-sales/summary",
  SUMMARY_ALT: "/api/v1/farmer/sales/summary",
  BASE: "/api/v1/farmer/sales",
  BASE_ALT: "/api/v1/farmer/my-sales",
  BY_ID: (id) => `/api/v1/farmer/my-sales/${id}`,
  BY_ID_ALT: (id) => `/api/v1/farmer/sales/${id}`,
};

export const FARMER_SELL_PRODUCTS = {
  BASE: "/api/v1/farmer/sales",
  BASE_ALT: "/api/v1/farmer/sell-products",
  OPTIONS: "/api/v1/farmer/sell-products/options",
  OPTIONS_ALT: "/api/v1/farmer/sales/options",
  VERIFY_OTP: (id) => `/api/v1/farmer/sell-products/${id}/verify-otp`,
  VERIFY_OTP_ALT1: (id) => `/api/v1/farmer/sell-products/${id}/verify`,
  VERIFY_OTP_ALT2: (id) => `/api/v1/farmer/sales/${id}/verify-otp`,
  VERIFY_OTP_ALT3: (id) => `/api/v1/farmer/sales/${id}/verify`,
  RESEND_OTP: (id) => `/api/v1/farmer/sell-products/${id}/resend-otp`,
  RESEND_OTP_ALT1: (id) => `/api/v1/farmer/sell-products/${id}/resend`,
  RESEND_OTP_ALT2: (id) => `/api/v1/farmer/sales/${id}/resend-otp`,
  RESEND_OTP_ALT3: (id) => `/api/v1/farmer/sales/${id}/resend`,
};

export const FARMER_OTP_CONFIRMATIONS = {
  SUMMARY: "/api/v1/farmer/otp-confirmations/summary",
  CHANNELS: "/api/v1/farmer/otp-confirmations/channels",
  BASE: "/api/v1/farmer/otp-confirmations",
  BY_ID: (id) => `/api/v1/farmer/otp-confirmations/${id}`,
  VERIFY: (id) => `/api/v1/farmer/otp-confirmations/${id}/verify`,
  VERIFY_ALT: (id) => `/api/v1/farmer/otp-confirmations/${id}/verify-otp`,
  RESEND: (id) => `/api/v1/farmer/otp-confirmations/${id}/resend`,
  RESEND_ALT: (id) => `/api/v1/farmer/otp-confirmations/${id}/resend-otp`,
  REJECT: (id) => `/api/v1/farmer/otp-confirmations/${id}/reject`,
  REJECT_ALT: (id) => `/api/v1/farmer/otp-confirmations/${id}/decline`,
};

export const FARMER_CONTACTS = {
  BASE: "/api/v1/farmer/contacts",
  BASE_ALT: "/api/contacts",
  BY_ID: (id) => `/api/v1/farmer/contacts/${id}`,
  BY_ID_ALT: (id) => `/api/contacts/${id}`,
};

export const CUSTOMER_MARKETPLACE = {
  CATEGORIES: "/api/v1/customer/marketplace/categories",
  PRODUCTS: "/api/v1/customer/marketplace/products",
  PRODUCT_BY_ID: (id) => `/api/v1/customer/marketplace/products/${id}`,
};

export const CUSTOMER_CART = {
  BASE: "/api/v1/customer/cart",
  ITEMS: "/api/v1/customer/cart/items",
  ITEM_BY_ID: (id) => `/api/v1/customer/cart/items/${id}`,
  CHECKOUT: "/api/v1/customer/cart/checkout",
};

export const CUSTOMER_ORDERS = {
  BASE: "/api/v1/customer/orders",
  BY_ID: (id) => `/api/v1/customer/orders/${id}`,
};

export const CUSTOMER_DASHBOARD = {
  SUMMARY: "/api/v1/customer/dashboard/summary",
};

export const CUSTOMER_NOTIFICATIONS = {
  BASE: "/api/v1/customer/notifications",
  SUMMARY: "/api/v1/customer/notifications/summary",
  MARK_READ: (id) => `/api/v1/customer/notifications/${id}/read`,
  READ_ALL: "/api/v1/customer/notifications/read-all",
  DELETE: (id) => `/api/v1/customer/notifications/${id}`,
};

export const CUSTOMER_PURCHASES = {
  BASE: "/api/v1/customer/purchases",
  SUMMARY: "/api/v1/customer/purchases/summary",
  BY_ID: (id) => `/api/v1/customer/purchases/${id}`,
};

export const CUSTOMER_CONFIRMATIONS = {
  BASE: "/api/v1/customer/confirmations",
  BY_ID: (id) => `/api/v1/customer/confirmations/${id}`,
  VERIFY: (id) => `/api/v1/customer/confirmations/${id}/verify`,
  RESEND: (id) => `/api/v1/customer/confirmations/${id}/resend`,
  REJECT: (id) => `/api/v1/customer/confirmations/${id}/reject`,
};

// --------------------------------------------------
// AUTHENTICATION
// --------------------------------------------------
export const Auth = {
  login: endpoint("POST", "/api/v1/Auth/login"),
  refresh: endpoint("POST", "/api/v1/Auth/refresh"),
  logout: endpoint("POST", "/api/v1/Auth/logout"),
  forgotPassword: endpoint("POST", "/api/v1/Auth/forgot-password"),
  verifyOtp: endpoint("POST", "/api/v1/Auth/verify-otp"),
  resetPassword: endpoint("POST", "/api/v1/Auth/reset-password"),
};

// --------------------------------------------------
// REGISTRATION
// --------------------------------------------------
export const Registration = {
  sendMobileOtp: endpoint("POST", "/api/v1/Registration/send-mobile-otp"),
  verifyMobileOtp: endpoint("POST", "/api/v1/Registration/verify-mobile-otp"),
  register: endpoint("POST", "/api/v1/Registration"),
};

// --------------------------------------------------
// ROLE ACCESS
// --------------------------------------------------
export const RoleAccess = {
  farmer: endpoint("GET", "/api/v1/role-access/farmer"),
  customer: endpoint("GET", "/api/v1/role-access/customer"),
  middleman: endpoint("GET", "/api/v1/role-access/middleman"),
  vendor: endpoint("GET", "/api/v1/role-access/vendor"),
  profile: endpoint("GET", "/api/v1/role-access/profile"),
  businessAccess: endpoint("GET", "/api/v1/role-access/business-access"),
};

// --------------------------------------------------
// MIDDLEMAN - DASHBOARD
// --------------------------------------------------
export const MiddlemanDashboard = {
  get: endpoint("GET", "/api/v1/middleman/dashboard"),
};

// --------------------------------------------------
// MIDDLEMAN - FARMERS
// --------------------------------------------------
export const MiddlemanFarmers = {
  getAll: endpoint("GET", "/api/v1/middleman/farmers"),
  create: endpoint("POST", "/api/v1/middleman/farmers"),
  getById: endpoint("GET", "/api/v1/middleman/farmers/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/farmers/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/farmers/{id}"),
  history: endpoint("GET", "/api/v1/middleman/farmers/{id}/history"),
};

// --------------------------------------------------
// MIDDLEMAN - CUSTOMERS
// --------------------------------------------------
export const MiddlemanCustomers = {
  getAll: endpoint("GET", "/api/v1/middleman/customers"),
  create: endpoint("POST", "/api/v1/middleman/customers"),
  getById: endpoint("GET", "/api/v1/middleman/customers/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/customers/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/customers/{id}"),
  history: endpoint("GET", "/api/v1/middleman/customers/{id}/history"),
};

// --------------------------------------------------
// MIDDLEMAN - CUSTOMER SALES
// --------------------------------------------------
export const MiddlemanCustomerSales = {
  getAll: endpoint("GET", "/api/v1/middleman/customer-sales"),
  create: endpoint("POST", "/api/v1/middleman/customer-sales"),
  getById: endpoint("GET", "/api/v1/middleman/customer-sales/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/customer-sales/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/customer-sales/{id}"),
};

// --------------------------------------------------
// MIDDLEMAN - INVENTORY
// --------------------------------------------------
export const MiddlemanInventory = {
  get: endpoint("GET", "/api/v1/middleman/inventory"),
  getAll: endpoint("GET", "/api/v1/middleman/inventory"),
  createBatch: endpoint("POST", "/api/v1/middleman/inventory/batches"),
  updateBatch: endpoint("PUT", "/api/v1/middleman/inventory/batches/{id}"),
  deleteBatch: endpoint("DELETE", "/api/v1/middleman/inventory/batches/{id}"),
};

// --------------------------------------------------
// MIDDLEMAN - LEDGER
// --------------------------------------------------
export const MiddlemanLedger = {
  getAll: endpoint("GET", "/api/v1/middleman/ledger"),
  create: endpoint("POST", "/api/v1/middleman/ledger"),
  update: endpoint("PUT", "/api/v1/middleman/ledger/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/ledger/{id}"),
  settle: endpoint("POST", "/api/v1/middleman/ledger/{id}/settle"),
  settlePost: endpoint("POST", "/api/v1/middleman/ledger/{id}/settle"),
  payments: endpoint("GET", "/api/v1/middleman/ledger/{id}/payments"),
};

// --------------------------------------------------
// MIDDLEMAN - NOTIFICATIONS
// --------------------------------------------------
export const MiddlemanNotifications = {
  getAll: endpoint("GET", "/api/v1/middleman/notifications"),
  create: endpoint("POST", "/api/v1/middleman/notifications"),
  markRead: endpoint("PATCH", "/api/v1/middleman/notifications/{id}/read"),
  markReadPatch: endpoint("PATCH", "/api/v1/middleman/notifications/{id}/read"),
  markAllRead: endpoint("PATCH", "/api/v1/middleman/notifications/read-all"),
  markAllReadPatch: endpoint("PATCH", "/api/v1/middleman/notifications/read-all"),
  delete: endpoint("DELETE", "/api/v1/middleman/notifications/{id}"),
};

// --------------------------------------------------
// MIDDLEMAN - OTP CONFIRMATIONS
// --------------------------------------------------
export const MiddlemanOtpConfirmations = {
  getAll: endpoint("GET", "/api/v1/middleman/confirmations"),
  verify: endpoint("POST", "/api/v1/middleman/confirmations/{id}/verify"),
  resend: endpoint("POST", "/api/v1/middleman/confirmations/{id}/resend"),
  reject: endpoint("POST", "/api/v1/middleman/confirmations/{id}/reject"),
};
export const MiddlemanConfirmations = MiddlemanOtpConfirmations;

// --------------------------------------------------
// MIDDLEMAN - PROFILE
// --------------------------------------------------
export const MiddlemanProfile = {
  get: endpoint("GET", "/api/v1/middleman/profile"),
  getAll: endpoint("GET", "/api/v1/middleman/profile/all"),
  getById: endpoint("GET", "/api/v1/middleman/profile/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/profile/{id}"),
  sendMobileOtp: endpoint("POST", "/api/v1/middleman/profile/mobile/send-otp"),
  verifyMobileOtp: endpoint("POST", "/api/v1/middleman/profile/mobile/verify-otp"),
};

// --------------------------------------------------
// MIDDLEMAN - PURCHASES
// --------------------------------------------------
export const MiddlemanPurchases = {
  getAll: endpoint("GET", "/api/v1/middleman/purchases"),
  create: endpoint("POST", "/api/v1/middleman/purchases"),
  getById: endpoint("GET", "/api/v1/middleman/purchases/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/purchases/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/purchases/{id}"),
  transportTracking: endpoint("GET", "/api/v1/middleman/purchases/{id}/transport-tracking"),
  confirmReceipt: endpoint("POST", "/api/v1/middleman/purchases/{id}/confirm-receipt"),
};

// --------------------------------------------------
// CENTRALIZED VENDOR <-> MIDDLEMAN TRANSACTIONS
// --------------------------------------------------
export const CentralizedTransactions = {
  list: endpoint("GET", "/api/v1/centralized-transactions"),
  byId: (transactionId) =>
    endpoint("GET", `/api/v1/centralized-transactions/${encodeURIComponent(transactionId)}`),
};

// --------------------------------------------------
// MIDDLEMAN - TRANSACTION HISTORY
// --------------------------------------------------
export const MiddlemanTransactionHistory = {
  getAll: endpoint("GET", "/api/v1/middleman/transaction-history"),
  incoming: endpoint("GET", "/api/v1/middleman/transaction-history/incoming/{source}"),
  incomingById: endpoint("GET", "/api/v1/middleman/transaction-history/incoming/{source}/{orderId}"),
  acceptIncoming: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/{source}/{orderId}/accept"),
  rejectIncoming: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/{source}/{orderId}/reject"),
  incomingCustomerPayments: endpoint("GET", "/api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments"),
  verifyIncomingCustomerPayment: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments/{attemptId}/verify"),
  rejectIncomingCustomerPayment: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/customer/{orderId}/payments/{attemptId}/reject"),
  incomingVendorPayments: endpoint("GET", "/api/v1/middleman/transaction-history/incoming/vendor/{orderId}/payments"),
  verifyIncomingVendorPayment: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/vendor/{orderId}/payments/{attemptId}/verify"),
  rejectIncomingVendorPayment: endpoint("POST", "/api/v1/middleman/transaction-history/incoming/vendor/{orderId}/payments/{attemptId}/reject"),
  updateFulfilmentStatus: endpoint("PUT", "/api/v1/middleman/transaction-history/incoming/{source}/{orderId}/fulfilment-status"),
};

// --------------------------------------------------
// MIDDLEMAN - VENDOR SALES
// --------------------------------------------------
export const MiddlemanVendorSales = {
  getAll: endpoint("GET", "/api/v1/middleman/vendor-sales"),
  create: endpoint("POST", "/api/v1/middleman/vendor-sales"),
  getById: endpoint("GET", "/api/v1/middleman/vendor-sales/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/vendor-sales/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/vendor-sales/{id}"),
};

// --------------------------------------------------
// MIDDLEMAN - VENDORS
// --------------------------------------------------
export const MiddlemanVendors = {
  getAll: endpoint("GET", "/api/v1/middleman/vendors"),
  create: endpoint("POST", "/api/v1/middleman/vendors"),
  getById: endpoint("GET", "/api/v1/middleman/vendors/{id}"),
  update: endpoint("PUT", "/api/v1/middleman/vendors/{id}"),
  delete: endpoint("DELETE", "/api/v1/middleman/vendors/{id}"),
  history: endpoint("GET", "/api/v1/middleman/vendors/{id}/history"),
};

// --------------------------------------------------
// 1. VENDOR - DASHBOARD
// --------------------------------------------------
export const VendorDashboard = {
  get: endpoint("GET", "/api/v1/vendor/dashboard"),
  transactions: endpoint("GET", "/api/v1/vendor/dashboard/transactions"),
  search: endpoint("GET", "/api/v1/vendor/dashboard/search"),
  otpConfirmations: endpoint("GET", "/api/v1/vendor/dashboard/otp-confirmations"),
  verifyOtp: (partnerType, confirmationId) =>
    endpoint("POST", `/api/v1/vendor/dashboard/otp-confirmations/${partnerType}/${confirmationId}/verify`),
  exportTransactions: endpoint("GET", "/api/v1/vendor/dashboard/transactions/export"),
};

// --------------------------------------------------
// 2. VENDOR - PARTNERS (FARMERS)
// --------------------------------------------------
export const VendorFarmers = {
  overview: endpoint("GET", "/api/v1/vendor/partners/farmers/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/partners/farmers"),
  getById: endpoint("GET", "/api/v1/vendor/partners/farmers/{farmerId}"),
  create: endpoint("POST", "/api/v1/vendor/partners/farmers"),
  update: endpoint("PUT", "/api/v1/vendor/partners/farmers/{farmerId}"),
  updateStatus: endpoint("PATCH", "/api/v1/vendor/partners/farmers/{farmerId}/status"),
  transactions: endpoint("GET", "/api/v1/vendor/partners/farmers/{farmerId}/transactions"),
  payments: endpoint("GET", "/api/v1/vendor/partners/farmers/{farmerId}/payments"),
  otpConfirmations: endpoint("GET", "/api/v1/vendor/partners/farmers/{farmerId}/otp-confirmations"),
  export: endpoint("GET", "/api/v1/vendor/partners/farmers/export"),
};

// --------------------------------------------------
// 3. VENDOR - PARTNERS (MIDDLEMEN)
// --------------------------------------------------
export const VendorMiddlemen = {
  overview: endpoint("GET", "/api/v1/vendor/partners/middlemen/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/partners/middlemen"),
  getById: endpoint("GET", "/api/v1/vendor/partners/middlemen/{middlemanId}"),
  create: endpoint("POST", "/api/v1/vendor/partners/middlemen"),
  update: endpoint("PUT", "/api/v1/vendor/partners/middlemen/{middlemanId}"),
  updateStatus: endpoint("PATCH", "/api/v1/vendor/partners/middlemen/{middlemanId}/status"),
  transactions: endpoint("GET", "/api/v1/vendor/partners/middlemen/{middlemanId}/transactions"),
  payments: endpoint("GET", "/api/v1/vendor/partners/middlemen/{middlemanId}/payments"),
  otpConfirmations: endpoint("GET", "/api/v1/vendor/partners/middlemen/{middlemanId}/otp-confirmations"),
  export: endpoint("GET", "/api/v1/vendor/partners/middlemen/export"),
};

// --------------------------------------------------
// 4. VENDOR - PARTNERS (CUSTOMERS)
// --------------------------------------------------
export const VendorCustomers = {
  overview: endpoint("GET", "/api/v1/vendor/partners/customers/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/partners/customers"),
  getById: endpoint("GET", "/api/v1/vendor/partners/customers/{customerId}"),
  create: endpoint("POST", "/api/v1/vendor/partners/customers"),
  update: endpoint("PUT", "/api/v1/vendor/partners/customers/{customerId}"),
  updateStatus: endpoint("PATCH", "/api/v1/vendor/partners/customers/{customerId}/status"),
  export: endpoint("GET", "/api/v1/vendor/partners/customers/export"),
};

// --------------------------------------------------
// 5. VENDOR - PURCHASES / PROCUREMENT
// --------------------------------------------------
export const VendorPurchases = {
  summary: endpoint("GET", "/api/v1/vendor/purchases/summary"),
  getAll: endpoint("GET", "/api/v1/vendor/purchases"),
  getById: endpoint("GET", "/api/v1/vendor/purchases/{id}"),
  create: endpoint("POST", "/api/v1/vendor/purchases"),
  updateStatus: endpoint("PATCH", "/api/v1/vendor/purchases/{id}/status"),
  export: endpoint("GET", "/api/v1/vendor/purchases/export"),
};

// --------------------------------------------------
// 6. VENDOR - RAW MATERIAL INVENTORY
// --------------------------------------------------
export const VendorRawMaterialInventory = {
  overview: endpoint("GET", "/api/v1/vendor/inventory/raw-materials/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/inventory/raw-materials"),
  getById: endpoint("GET", "/api/v1/vendor/inventory/raw-materials/{stockId}"),
  create: endpoint("POST", "/api/v1/vendor/inventory/raw-materials"),
  movements: endpoint("GET", "/api/v1/vendor/inventory/raw-materials/movements"),
  export: endpoint("GET", "/api/v1/vendor/inventory/raw-materials/export"),
};

// --------------------------------------------------
// 7. VENDOR - PRODUCT PROCESSING
// --------------------------------------------------
export const VendorProcessing = {
  overview: endpoint("GET", "/api/v1/vendor/processing/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/processing/batches"),
  getById: endpoint("GET", "/api/v1/vendor/processing/batches/{processingId}"),
  create: endpoint("POST", "/api/v1/vendor/processing/batches"),
  export: endpoint("GET", "/api/v1/vendor/processing/export"),
};

// --------------------------------------------------
// 8. VENDOR - FINISHED PRODUCTS
// --------------------------------------------------
export const VendorFinishedProducts = {
  overview: endpoint("GET", "/api/v1/vendor/finished-products/overview"),
  getAll: endpoint("GET", "/api/v1/vendor/finished-products"),
  getById: endpoint("GET", "/api/v1/vendor/finished-products/{productId}"),
  create: endpoint("POST", "/api/v1/vendor/finished-products"),
  update: endpoint("PUT", "/api/v1/vendor/finished-products/{productId}"),
  adjustStock: endpoint("POST", "/api/v1/vendor/finished-products/{productId}/adjust-stock"),
  movements: endpoint("GET", "/api/v1/vendor/finished-products/{productId}/movements"),
  updateStatus: endpoint("PATCH", "/api/v1/vendor/finished-products/{productId}/status"),
  export: endpoint("GET", "/api/v1/vendor/finished-products/export"),
};

// --------------------------------------------------
// 9. VENDOR - SELL PRODUCTS & SALES HISTORY
// --------------------------------------------------
export const VendorSales = {
  catalogSummary: endpoint("GET", "/api/v1/vendor/sales/catalog-summary"),
  customers: endpoint("GET", "/api/v1/vendor/sales/customers"),
  customerById: endpoint("GET", "/api/v1/vendor/sales/customers/{customerUserId}"),
  batches: endpoint("GET", "/api/v1/vendor/sales/batches"),
  batchById: endpoint("GET", "/api/v1/vendor/sales/batches/{id}"),
  summary: endpoint("GET", "/api/v1/vendor/sales/summary"),
  getAll: endpoint("GET", "/api/v1/vendor/sales"),
  drafts: endpoint("GET", "/api/v1/vendor/sales/drafts"),
  getById: endpoint("GET", "/api/v1/vendor/sales/{id}"),
  create: endpoint("POST", "/api/v1/vendor/sales"),
  update: endpoint("PUT", "/api/v1/vendor/sales/{id}"),
  submit: endpoint("POST", "/api/v1/vendor/sales/{id}/submit"),
  delete: endpoint("DELETE", "/api/v1/vendor/sales/{id}"),
};

// --------------------------------------------------
// 10. VENDOR - CUSTOMER ORDERS
// --------------------------------------------------
export const VendorOrders = {
  summary: endpoint("GET", "/api/v1/vendor/orders/summary"),
  getAll: endpoint("GET", "/api/v1/vendor/orders"),
  history: endpoint("GET", "/api/v1/vendor/orders/history"),
  getById: endpoint("GET", "/api/v1/vendor/orders/{id}"),
  accept: endpoint("PUT", "/api/v1/vendor/orders/{id}/accept"),
  reject: endpoint("PUT", "/api/v1/vendor/orders/{id}/reject"),
  updateStatus: endpoint("PUT", "/api/v1/vendor/orders/{id}/status"),
  cancel: endpoint("POST", "/api/v1/vendor/orders/{id}/cancel"),
  getDispatch: endpoint("GET", "/api/v1/vendor/orders/{id}/dispatch"),
  saveDispatch: endpoint("PUT", "/api/v1/vendor/orders/{id}/dispatch"),
  updateDispatchStatus: endpoint("PUT", "/api/v1/vendor/orders/{id}/dispatch/status"),
  startTracking: endpoint("POST", "/api/v1/vendor/orders/{id}/tracking/start"),
  pauseTracking: endpoint("POST", "/api/v1/vendor/orders/{id}/tracking/pause"),
  resumeTracking: endpoint("POST", "/api/v1/vendor/orders/{id}/tracking/resume"),
  stopTracking: endpoint("POST", "/api/v1/vendor/orders/{id}/tracking/stop"),
  pushTrackingLocation: endpoint("POST", "/api/v1/vendor/orders/{id}/tracking/location"),
};

// --------------------------------------------------
// 11. VENDOR - OTP CONFIRMATIONS
// --------------------------------------------------
export const VendorConfirmations = {
  summary: endpoint("GET", "/api/v1/vendor/confirmations/summary"),
  getAll: endpoint("GET", "/api/v1/vendor/confirmations"),
  getById: endpoint("GET", "/api/v1/vendor/confirmations/{id}"),
  create: endpoint("POST", "/api/v1/vendor/confirmations"),
  verify: endpoint("POST", "/api/v1/vendor/confirmations/{id}/verify"),
  resend: endpoint("POST", "/api/v1/vendor/confirmations/{id}/resend"),
};

// --------------------------------------------------
// 12. VENDOR - MY LEDGER
// --------------------------------------------------
export const VendorLedger = {
  summary: endpoint("GET", "/api/v1/vendor/ledger/summary"),
  dayTotals: endpoint("GET", "/api/v1/vendor/ledger/day-totals"),
  getAll: endpoint("GET", "/api/v1/vendor/ledger"),
  getById: endpoint("GET", "/api/v1/vendor/ledger/{id}"),
  paySupplier: endpoint("POST", "/api/v1/vendor/ledger/pay-supplier"),
  receipts: endpoint("POST", "/api/v1/vendor/ledger/receipts"),
  settle: endpoint("POST", "/api/v1/vendor/ledger/{id}/settle"),
};

// --------------------------------------------------
// 13. VENDOR - NOTIFICATIONS
// --------------------------------------------------
export const VendorNotifications = {
  summary: endpoint("GET", "/api/v1/vendor/notifications/summary"),
  getAll: endpoint("GET", "/api/v1/vendor/notifications"),
  markRead: endpoint("PUT", "/api/v1/vendor/notifications/{id}/read"),
  markAllRead: endpoint("PUT", "/api/v1/vendor/notifications/read-all"),
  delete: endpoint("DELETE", "/api/v1/vendor/notifications/{id}"),
};

// --------------------------------------------------
// 14. VENDOR - PROFILE & BANK DETAILS
// --------------------------------------------------
export const VendorProfile = {
  get: endpoint("GET", "/api/v1/vendor/profile"),
  getAll: endpoint("GET", "/api/v1/vendor/profile/all"),
  getById: endpoint("GET", "/api/v1/vendor/profile/{id}"),
  update: endpoint("PUT", "/api/v1/vendor/profile/{id}"),
  updateProfile: endpoint("PUT", "/api/v1/vendor/profile"),
  getBankDetails: endpoint("GET", "/api/v1/vendor/profile/bank-details"),
  updateBankDetails: endpoint("PUT", "/api/v1/vendor/profile/bank-details"),
  sendMobileOtp: endpoint("POST", "/api/v1/vendor/profile/mobile-change/request-otp"),
  verifyMobileOtp: endpoint("POST", "/api/v1/vendor/profile/mobile-change/verify-otp"),
};

// --------------------------------------------------
// UNTOUCHED EXISTING PORTAL ENDPOINTS PRESERVED
// --------------------------------------------------
export const CustomerProfile = {
  get: "/api/customer/profile",
  update: "/api/customer/profile",
  sendMobileOtp: "/api/customer/profile/mobile/send-otp",
  verifyMobileOtp: "/api/customer/profile/mobile/verify-otp",
  addresses: "/api/customer/profile/addresses",
  addressById: (id) => `/api/customer/profile/addresses/${id}`,
  setDefaultAddress: (id) => `/api/customer/profile/addresses/${id}/default`,
};

export const FarmerCrops = {
  getAll: "/api/v1/farmer/crops",
  create: "/api/v1/farmer/crops",
  getOptions: "/api/v1/farmer/crops/options",
  getById: (id) => `/api/v1/farmer/crops/${id}`,
  update: (id) => `/api/v1/farmer/crops/${id}`,
  delete: (id) => `/api/v1/farmer/crops/${id}`,
  addStock: (id) => `/api/v1/farmer/crops/${id}/add-stock`,
};

export const FarmerSales = {
  getAll: "/api/v1/farmer/sales",
  create: "/api/v1/farmer/sales",
  getOptions: "/api/v1/farmer/sales/options",
  getById: (id) => `/api/v1/farmer/sales/${id}`,
  verifyOtp: (id) => `/api/v1/farmer/sales/${id}/verify-otp`,
  resendOtp: (id) => `/api/v1/farmer/sales/${id}/resend-otp`,
};

export const FarmerMarketPrices = {
  getAll: "/api/v1/farmer/market-prices",
  getStates: "/api/v1/farmer/market-prices/states",
  getCommodities: "/api/v1/farmer/market-prices/commodities",
  getById: (id) => `/api/v1/farmer/market-prices/${encodeURIComponent(id)}`,
  getChart: (id) => `/api/v1/farmer/market-prices/${encodeURIComponent(id)}/chart`,
};

// --------------------------------------------------
// FARMER - NOTIFICATIONS
// --------------------------------------------------
export const FarmerNotifications = {
  stats: endpoint("GET", "/api/v1/farmer/notifications/stats"),
  getAll: endpoint("GET", "/api/v1/farmer/notifications"),
  create: endpoint("POST", "/api/v1/farmer/notifications"),
  markRead: endpoint("PATCH", "/api/v1/farmer/notifications/{id}/read"),
  markAllRead: endpoint("PATCH", "/api/v1/farmer/notifications/read-all"),
  delete: endpoint("DELETE", "/api/v1/farmer/notifications/{id}"),
};

export const FARMER_SALES = {
  BASE: "/api/v1/farmer/sales",
  OPTIONS: "/api/v1/farmer/sales/options",
  BY_ID: (id) => `/api/v1/farmer/sales/${id}`,
  VERIFY_OTP: (id) => `/api/v1/farmer/sales/${id}/verify-otp`,
  RESEND_OTP: (id) => `/api/v1/farmer/sales/${id}/resend-otp`,
};

export const FarmerProfile = {
  getAll: "/api/v1/farmer/profile/all",
  get: "/api/v1/farmer/profile",
  update: "/api/v1/farmer/profile",
  getBankDetails: "/api/v1/farmer/profile/bank-details",
  updateBankDetails: "/api/v1/farmer/profile/bank-details",
  sendMobileOtp: "/api/v1/farmer/profile/change-mobile/send-otp",
  verifyMobileOtp: "/api/v1/farmer/profile/change-mobile/verify-otp",
  changePassword: "/api/v1/farmer/profile/change-password",
};

export const FarmerOrders = {
  summary: "/api/v1/farmer/orders/summary",
  filters: "/api/v1/farmer/orders/filters",
  list: "/api/v1/farmer/orders",
  vendors: "/api/v1/farmer/orders/vendors",
  middlemen: "/api/v1/farmer/orders/middlemen",
  customers: "/api/v1/farmer/orders/customers",
  export: "/api/v1/farmer/orders/export",
  print: "/api/v1/farmer/orders/print",
  byId: (id) => `/api/v1/farmer/orders/${id}`,
  updateStatus: (id) => `/api/v1/farmer/orders/${id}/status`,
  accept: (id) => `/api/v1/farmer/orders/${id}/accept`,
  reject: (id) => `/api/v1/farmer/orders/${id}/reject`,
  cancel: (id) => `/api/v1/farmer/orders/${id}/cancel`,
  payments: (id) => `/api/v1/farmer/orders/${id}/payments`,
  verifyPayment: (id, attemptId) => `/api/v1/farmer/orders/${id}/payments/${attemptId}/verify`,
  rejectPayment: (id, attemptId) => `/api/v1/farmer/orders/${id}/payments/${attemptId}/reject`,
};

// Aliases for backward compatibility
export const MIDDLEMAN_FARMERS = {
  BASE: "/api/v1/middleman/farmers",
  BY_ID: (id) => `/api/v1/middleman/farmers/${id}`,
  HISTORY: (id) => `/api/v1/middleman/farmers/${id}/history`,
};

export const MIDDLEMAN_PURCHASES = {
  BASE: "/api/v1/middleman/purchases",
  BY_ID: (id) => `/api/v1/middleman/purchases/${id}`,
};

export const MIDDLEMAN_VENDORS = {
  BASE: "/api/v1/middleman/vendors",
  BY_ID: (id) => `/api/v1/middleman/vendors/${id}`,
};

export const MIDDLEMAN_VENDOR_SALES = {
  BASE: "/api/v1/middleman/vendor-sales",
  BY_ID: (id) => `/api/v1/middleman/vendor-sales/${id}`,
};

export const AUTH = {
  LOGIN: "/api/v1/Auth/login",
  FORGOT_PASSWORD: "/api/v1/Auth/forgot-password",
  VERIFY_OTP: "/api/v1/Auth/verify-otp",
  RESET_PASSWORD: "/api/v1/Auth/reset-password",
};

export const REGISTRATION = {
  SEND_MOBILE_OTP: "/api/v1/Registration/send-mobile-otp",
  VERIFY_MOBILE_OTP: "/api/v1/Registration/verify-mobile-otp",
  REGISTER: "/api/v1/Registration",
};

export const ROLE_ACCESS = {
  FARMER: "/api/v1/role-access/farmer",
  CUSTOMER: "/api/v1/role-access/customer",
  MIDDLEMAN: "/api/v1/role-access/middleman",
  VENDOR: "/api/v1/role-access/vendor",
  PROFILE: "/api/v1/role-access/profile",
  BUSINESS_ACCESS: "/api/v1/role-access/business-access",
};

export const MIDDLEMAN_PROFILE = {
  PROFILE: "/api/v1/middleman/profile",
  BY_ID: (id) => `/api/v1/middleman/profile/${id}`,
  SEND_MOBILE_OTP: "/api/v1/middleman/profile/mobile/send-otp",
  VERIFY_MOBILE_OTP: "/api/v1/middleman/profile/mobile/verify-otp",
};

export const VENDOR_PROFILE = {
  PROFILE: "/api/v1/vendor/profile",
  BY_ID: (vendorId) => `/api/v1/vendor/profile/${vendorId}`,
  BANK_DETAILS: "/api/v1/vendor/profile/bank-details",
  REQUEST_MOBILE_OTP: "/api/v1/vendor/profile/mobile-change/request-otp",
  VERIFY_MOBILE_OTP: "/api/v1/vendor/profile/mobile-change/verify-otp",
};

export const CUSTOMER_PROFILE = {
  PROFILE: "/api/customer/profile",
  ADDRESSES: "/api/customer/profile/addresses",
  ADDRESS_BY_ID: (id) => `/api/customer/profile/addresses/${id}`,
  SET_DEFAULT_ADDRESS: (id) => `/api/customer/profile/addresses/${id}/default`,
  SEND_MOBILE_OTP: "/api/customer/profile/mobile/send-otp",
  VERIFY_MOBILE_OTP: "/api/customer/profile/mobile/verify-otp",
};

export const CUSTOMER = {
  DASHBOARD_SUMMARY: "/api/v1/customer/dashboard/summary",
  MARKETPLACE_CATEGORIES: "/api/v1/customer/marketplace/categories",
  MARKETPLACE_PRODUCTS: "/api/v1/customer/marketplace/products",
  MARKETPLACE_PRODUCT_BY_ID: (id) => `/api/v1/customer/marketplace/products/${id}`,
  CART: "/api/v1/customer/cart",
  CART_ITEMS: "/api/v1/customer/cart/items",
  CART_ITEM_BY_ID: (id) => `/api/v1/customer/cart/items/${id}`,
  CHECKOUT: "/api/v1/customer/cart/checkout",
  ORDERS: "/api/v1/customer/orders",
  ORDER_BY_ID: (id) => `/api/v1/customer/orders/${id}`,
  PURCHASES: "/api/v1/customer/purchases",
  PURCHASE_SUMMARY: "/api/v1/customer/purchases/summary",
  PURCHASE_BY_ID: (id) => `/api/v1/customer/purchases/${id}`,
  CONFIRMATIONS: "/api/v1/customer/confirmations",
  CONFIRMATION_BY_ID: (id) => `/api/v1/customer/confirmations/${id}`,
  VERIFY_CONFIRMATION: (id) => `/api/v1/customer/confirmations/${id}/verify`,
  RESEND_CONFIRMATION: (id) => `/api/v1/customer/confirmations/${id}/resend`,
  REJECT_CONFIRMATION: (id) => `/api/v1/customer/confirmations/${id}/reject`,
  NOTIFICATIONS: "/api/v1/customer/notifications",
  NOTIFICATION_SUMMARY: "/api/v1/customer/notifications/summary",
  MARK_NOTIFICATION_READ: (id) => `/api/v1/customer/notifications/${id}/read`,
  MARK_ALL_NOTIFICATIONS_READ: "/api/v1/customer/notifications/read-all",
  NOTIFICATION_BY_ID: (id) => `/api/v1/customer/notifications/${id}`,
};

export const FARMER_PROFILE = {
  ALL: "/api/v1/farmer/profile/all",
  PROFILE: "/api/v1/farmer/profile",
  BANK_DETAILS: "/api/v1/farmer/profile/bank-details",
  SEND_MOBILE_OTP: "/api/v1/farmer/profile/change-mobile/send-otp",
  VERIFY_MOBILE_OTP: "/api/v1/farmer/profile/change-mobile/verify-otp",
  CHANGE_PASSWORD: "/api/v1/farmer/profile/change-password",
};

const API_ENDPOINTS = {
  Auth,
  Registration,
  RoleAccess,
  CustomerProfile,
  FarmerCrops,
  FarmerSales,
  FarmerMarketPrices,
  FarmerNotifications,
  FARMER_SALES,
  FarmerProfile,
  FarmerOrders,
  MiddlemanDashboard,
  MiddlemanFarmers,
  MiddlemanCustomers,
  MiddlemanCustomerSales,
  MiddlemanInventory,
  MiddlemanLedger,
  MiddlemanNotifications,
  MiddlemanOtpConfirmations,
  MiddlemanConfirmations,
  MiddlemanProfile,
  MiddlemanPurchases,
  MiddlemanTransactionHistory,
  CentralizedTransactions,
  MiddlemanVendorSales,
  MiddlemanVendors,
  VendorDashboard,
  VendorCustomers,
  VendorFarmers,
  VendorFinishedProducts,
  VendorMiddlemen,
  VendorProcessing,
  VendorPurchases,
  VendorRawMaterialInventory,
  VendorSales,
  VendorOrders,
  VendorLedger,
  VendorNotifications,
  VendorConfirmations,
  VendorProfile,
  MIDDLEMAN_FARMERS,
  MIDDLEMAN_PURCHASES,
  MIDDLEMAN_VENDORS,
  MIDDLEMAN_VENDOR_SALES,
  AUTH,
  REGISTRATION,
  ROLE_ACCESS,
  MIDDLEMAN_PROFILE,
  VENDOR_PROFILE,
  CUSTOMER_PROFILE,
  CUSTOMER_MARKETPLACE,
  CUSTOMER_CART,
  CUSTOMER_ORDERS,
  CUSTOMER_DASHBOARD,
  CUSTOMER_NOTIFICATIONS,
  CUSTOMER_PURCHASES,
  CUSTOMER_CONFIRMATIONS,
  CUSTOMER,
  FARMER_PROFILE,
  FARMER_CROPS,
  FARMER_MY_SALES,
  FARMER_SELL_PRODUCTS,
  FARMER_OTP_CONFIRMATIONS,
  FARMER_CONTACTS,
};

export default API_ENDPOINTS;
