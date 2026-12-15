import { fetchAllMiddlemanProfiles } from './profileService';
import {
  dashboardService,
  farmerService,
  purchaseService,
  inventoryService,
  ledgerService,
  notificationService,
  transactionHistoryService,
} from './middleman';

/**
 * Legacy import compatibility wrapper backed by live Middleman REST APIs
 * (replaces the deprecated localStorage mock implementation).
 */
export const middlemanService = {
  getAll: fetchAllMiddlemanProfiles,
  dashboard: dashboardService,
  farmers: farmerService,
  purchases: purchaseService,
  inventory: inventoryService,
  ledger: ledgerService,
  notifications: notificationService,
  transactionHistory: transactionHistoryService,
};

export default middlemanService;
