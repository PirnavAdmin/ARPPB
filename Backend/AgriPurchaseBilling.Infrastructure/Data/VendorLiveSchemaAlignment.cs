using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// Aligns the migration-only Vendor model with the schema that ACTUALLY exists in the shared database.
    ///
    /// Why: the Vendor tables were created by raw SQL scripts (DatabaseScripts/VendorOperationsSetup.sql,
    /// VendorPortalTables.sql, ...) long before EF migrations, and the runtime entity mappings are looser than
    /// the real tables (e.g. varchar(150) columns are mapped as longtext, DB defaults and several DB-only
    /// columns are not on the entity classes). A baseline snapshot built from the loose mappings would describe
    /// a schema that does not exist and the next real migration would try to "fix" hundreds of columns.
    ///
    /// The data below (VendorLiveSchemaAlignment.Data.cs) was generated from a READ-ONLY dump of
    /// information_schema and is applied to VendorDbContext ONLY. Runtime contexts and entity classes are untouched.
    /// Re-check with VendorBaselineReview.sql / the schema comparison whenever the live schema changes.
    /// </summary>
    internal static partial class VendorLiveSchemaAlignment
    {
        public static void Apply(ModelBuilder modelBuilder)
        {
            Type EntityClr(string table) => modelBuilder.Model.GetEntityTypes()
                .Single(e => e.GetTableName() == table).ClrType;

            foreach (var (table, collation) in Collations)
            {
                modelBuilder.Entity(EntityClr(table)).HasCharSet("utf8mb4").UseCollation(collation);
            }

            foreach (var (table, column, clr, storeType, nullable, defaultSql) in ExtraColumns)
            {
                var type = ResolveClrType(clr, nullable);
                var pb = modelBuilder.Entity(EntityClr(table)).Property(type, column)
                    .HasColumnName(column)
                    .HasColumnType(storeType)
                    .IsRequired(!nullable);
                if (defaultSql != null) pb.HasDefaultValueSql(defaultSql);
            }

            foreach (var (table, property, storeType, defaultSql, required) in ColumnFixes)
            {
                var pb = modelBuilder.Entity(EntityClr(table)).Property(property);
                if (storeType != null) pb.HasColumnType(storeType);
                if (defaultSql != null) pb.HasDefaultValueSql(defaultSql);
                if (required != -1) pb.IsRequired(required == 1);
            }

            foreach (var (table, properties, name, unique) in Indexes)
            {
                modelBuilder.Entity(EntityClr(table)).HasIndex(properties).HasDatabaseName(name).IsUnique(unique);
            }

            foreach (var (table, properties, principalTable, name) in ForeignKeyNames)
            {
                var fk = modelBuilder.Entity(EntityClr(table)).Metadata.GetForeignKeys()
                    .Single(f => f.PrincipalEntityType.GetTableName() == principalTable
                                 && f.Properties.Select(p => p.Name).SequenceEqual(properties));
                fk.SetConstraintName(name);
            }
        }

        private static Type ResolveClrType(string clr, bool nullable)
        {
            Type t = clr switch
            {
                "string" => typeof(string),
                "long" => typeof(long),
                "int" => typeof(int),
                "decimal" => typeof(decimal),
                "bool" => typeof(bool),
                "DateTime" => typeof(DateTime),
                "byte[]" => typeof(byte[]),
                _ => throw new NotSupportedException($"Unmapped CLR type '{clr}'")
            };
            return nullable && t.IsValueType ? typeof(Nullable<>).MakeGenericType(t) : t;
        }
    }
}
