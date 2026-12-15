using System;
using System.Data;
using System.Data.Common;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// Shared ADO.NET stored-procedure helper for Middleman services using the active EF DbContext connection.
    /// Translates SQLSTATE 45000 ("httpStatus|message") into VendorPortalException.
    /// </summary>
    internal static class MiddlemanSpHelper
    {
        public static async Task<int> ExecuteSpNonQueryAsync(
            DbContext context,
            string procedureName,
            params (string Name, object? Value)[] parameters)
        {
            var conn = context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();

            try
            {
                await using var cmd = BuildCommand(context, conn, procedureName, parameters);
                return await cmd.ExecuteNonQueryAsync();
            }
            catch (MySqlException ex) when (ex.SqlState == "45000")
            {
                throw Translate(ex);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        public static async Task<T> ExecuteSpReaderAsync<T>(
            DbContext context,
            string procedureName,
            Func<DbDataReader, Task<T>> read,
            params (string Name, object? Value)[] parameters)
        {
            var conn = context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync();

            try
            {
                await using var cmd = BuildCommand(context, conn, procedureName, parameters);
                await using var reader = await cmd.ExecuteReaderAsync();
                return await read(reader);
            }
            catch (MySqlException ex) when (ex.SqlState == "45000")
            {
                throw Translate(ex);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        private static DbCommand BuildCommand(
            DbContext context,
            DbConnection conn,
            string procedureName,
            (string Name, object? Value)[] parameters)
        {
            var cmd = conn.CreateCommand();
            cmd.CommandText = procedureName;
            cmd.CommandType = CommandType.StoredProcedure;
            var currentTx = context.Database.CurrentTransaction?.GetDbTransaction();
            if (currentTx != null)
            {
                cmd.Transaction = currentTx;
            }
            foreach (var (name, value) in parameters)
            {
                var p = cmd.CreateParameter();
                p.ParameterName = name;
                p.Value = value ?? DBNull.Value;
                cmd.Parameters.Add(p);
            }
            return cmd;
        }

        private static VendorPortalException Translate(MySqlException ex)
        {
            var separator = ex.Message.IndexOf('|');
            if (separator > 0 && int.TryParse(ex.Message[..separator], out var status))
            {
                return new VendorPortalException(status, ex.Message[(separator + 1)..]);
            }
            return new VendorPortalException(400, ex.Message);
        }
    }
}
