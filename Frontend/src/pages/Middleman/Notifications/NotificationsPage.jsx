import React from 'react';
import { useMiddleman } from '../../../context/middleman';
import { NOTIFICATION_CATEGORIES as MIDDLEMAN_NOTIFICATION_CATEGORIES } from '../../../data/mock/middleman/notificationData';
import SharedNotifications from '../../../components/shared/notifications/Notifications';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { CardGridSkeleton, SectionSkeleton } from '../components/common/LoadingState';

export const NotificationsPage = () => {
  const {
    notifications,
    loadingStates,
    markNotificationAsRead,
    markAllNotificationsAsRead,
    deleteNotification,
  } = useMiddleman();

  if (loadingStates?.notifications && notifications.length === 0) {
    return (
      <div className="space-y-6">
        <MiddlemanPageHeader
          title="System Notifications & Operational Alerts"
          subtitle="Real-time alerts for farmer purchases, vendor & customer sales, OTP confirmations, inventory thresholds, and payment settlements"
        />
        <CardGridSkeleton count={4} columnsClass="grid-cols-2 sm:grid-cols-4 gap-3.5" />
        <div className="p-4 sm:p-5 rounded-2xl border border-[#E2E8F0] bg-white shadow-xs">
          <SectionSkeleton rows={5} />
        </div>
      </div>
    );
  }

  return (
    <SharedNotifications
      portal="middleman"
      title="System Notifications & Operational Alerts"
      subtitle="Real-time alerts for farmer purchases, vendor & customer sales, OTP confirmations, inventory thresholds, and payment settlements"
      notifications={notifications}
      categories={MIDDLEMAN_NOTIFICATION_CATEGORIES}
      onMarkRead={markNotificationAsRead}
      onMarkAllRead={markAllNotificationsAsRead}
      onDelete={deleteNotification}
    />
  );
};

export default NotificationsPage;
