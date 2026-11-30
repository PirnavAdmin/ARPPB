/**
 * AgriConnect Farmer Portal - Unified Dashboard API Service
 * Calls the single master endpoint:
 * - GET /api/v1/farmer/dashboard
 * - GET /api/v1/farmer/dashboard/summary
 * 
 * Returns complete aggregated dashboard screen data:
 * - Profile details
 * - Top KPI summary metrics (Crops, Available Stock, Sold Quantity, Revenue, Receivables, Pending OTPs, Unread Alerts)
 * - 6-month sales trend
 * - Crop-wise sales breakdown
 * - 3-way Buyer Channel Distribution (Middlemen, Vendors, Customers)
 * - Payment breakdown
 * - Crops inventory
 * - Recent sales
 * - Pending OTP authorizations
 * - Mandi daily market prices
 */

import api from '../API/Config';
import { FARMER_DASHBOARD } from '../API/Endpoints';

export async function fetchFarmerDashboardApi(userId = null) {
  const params = {};
  if (userId) {
    params.userId = userId;
  }

  try {
    const response = await api.get(FARMER_DASHBOARD.BASE, { params });
    const body = response?.data;
    return body?.data || body;
  } catch (error) {
    console.warn('Failed to fetch unified farmer dashboard from backend:', error?.message);
    throw error;
  }
}

export default {
  fetchFarmerDashboardApi,
};
