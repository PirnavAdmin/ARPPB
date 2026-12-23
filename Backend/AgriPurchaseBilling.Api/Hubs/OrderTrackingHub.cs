using System.Security.Claims;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Api.Hubs
{
    [Authorize]
    public class OrderTrackingHub : Hub
    {
        private readonly AppDbContext _db;

        public OrderTrackingHub(AppDbContext db)
        {
            _db = db;
        }

        public static string GroupName(long orderId) => $"order-tracking-{orderId}";
        public static string MiddlemanCustomerGroupName(long orderId) => $"mc-order-tracking-{orderId}";
        public static string MiddlemanVendorGroupName(long orderId) => $"mv-order-tracking-{orderId}";

        public async Task JoinOrderTracking(long orderId)
        {
            if (orderId <= 0)
            {
                throw new HubException("Invalid order ID.");
            }

            string? userIdClaim = Context.User?.FindFirst(ClaimTypes.NameIdentifier)?.Value
                ?? Context.User?.FindFirst("sub")?.Value
                ?? Context.User?.FindFirst("userId")?.Value;

            if (!long.TryParse(userIdClaim, out long userId) || userId <= 0)
            {
                throw new HubException("Unauthorized.");
            }

            bool isCustomerOwner = await _db.VpSales.AsNoTracking()
                .AnyAsync(s => s.Id == orderId && s.CustomerUserId == userId);

            bool isVendorOwner = false;
            if (!isCustomerOwner)
            {
                isVendorOwner = await _db.VpSales.AsNoTracking()
                    .Join(_db.Vendors.AsNoTracking(),
                        s => s.VendorId,
                        v => v.Id,
                        (s, v) => new { s.Id, v.UserId })
                    .AnyAsync(x => x.Id == orderId && x.UserId == userId);
            }

            if (!isCustomerOwner && !isVendorOwner)
            {
                throw new HubException("You are not authorized to track this order.");
            }

            await Groups.AddToGroupAsync(Context.ConnectionId, GroupName(orderId));
        }

        public async Task LeaveOrderTracking(long orderId)
        {
            if (orderId > 0)
            {
                await Groups.RemoveFromGroupAsync(Context.ConnectionId, GroupName(orderId));
            }
        }

        public Task JoinMiddlemanCustomerOrderTracking(long orderId) =>
            JoinMiddlemanOrderTrackingAsync("mc", MiddlemanCustomerGroupName(orderId), orderId);

        public async Task LeaveMiddlemanCustomerOrderTracking(long orderId)
        {
            if (orderId > 0)
            {
                await Groups.RemoveFromGroupAsync(Context.ConnectionId, MiddlemanCustomerGroupName(orderId));
            }
        }

        public Task JoinMiddlemanVendorOrderTracking(long orderId) =>
            JoinMiddlemanOrderTrackingAsync("mv", MiddlemanVendorGroupName(orderId), orderId);

        public async Task LeaveMiddlemanVendorOrderTracking(long orderId)
        {
            if (orderId > 0)
            {
                await Groups.RemoveFromGroupAsync(Context.ConnectionId, MiddlemanVendorGroupName(orderId));
            }
        }

        private async Task JoinMiddlemanOrderTrackingAsync(string source, string groupName, long orderId)
        {
            if (orderId <= 0)
            {
                throw new HubException("Invalid order ID.");
            }

            string? userIdClaim = Context.User?.FindFirst(ClaimTypes.NameIdentifier)?.Value
                ?? Context.User?.FindFirst("sub")?.Value
                ?? Context.User?.FindFirst("userId")?.Value;

            if (!long.TryParse(userIdClaim, out long userId) || userId <= 0)
            {
                throw new HubException("Unauthorized.");
            }

            var conn = _db.Database.GetDbConnection();
            if (conn.State != System.Data.ConnectionState.Open)
            {
                await conn.OpenAsync();
            }

            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_hub_verify_order_tracking_owner(@p_source, @p_order_id, @p_user_id);";
            var pSource = cmd.CreateParameter();
            pSource.ParameterName = "@p_source";
            pSource.Value = source;
            cmd.Parameters.Add(pSource);

            var pOrder = cmd.CreateParameter();
            pOrder.ParameterName = "@p_order_id";
            pOrder.Value = orderId;
            cmd.Parameters.Add(pOrder);

            var pUser = cmd.CreateParameter();
            pUser.ParameterName = "@p_user_id";
            pUser.Value = userId;
            cmd.Parameters.Add(pUser);

            bool authorized = false;
            await using var reader = await cmd.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                authorized = !reader.IsDBNull(0) && Convert.ToInt32(reader.GetValue(0)) == 1;
            }

            if (!authorized)
            {
                throw new HubException("You are not authorized to track this order.");
            }

            await Groups.AddToGroupAsync(Context.ConnectionId, groupName);
        }
    }
}

