#!/usr/bin/env python3

"""
Iceberg Maintenance Toolkit
Comprehensive toolkit for Iceberg table maintenance operations on EMR

This toolkit provides:
1. Data migration utilities (Snowflake -> Iceberg)
2. Table maintenance operations (optimize, expire, cleanup)
3. Performance monitoring and statistics
4. Schema evolution management
"""

import argparse
import logging
import sys
import time
from datetime import datetime, timedelta
from typing import Dict, List, Optional, Tuple

try:
    from pyspark.sql import SparkSession
    from pyspark.sql.functions import col, count, sum as spark_sum, max as spark_max, min as spark_min
    from pyspark.sql.types import StructType
except ImportError:
    print("ERROR: PySpark not available. This script must run on an EMR cluster with Spark.")
    sys.exit(1)

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

class IcebergMaintenanceToolkit:
    """Main toolkit class for Iceberg maintenance operations."""

    def __init__(self, catalog_name: str = "glue_catalog",
                 warehouse_location: str = None):
        """Initialize the toolkit with Spark session and catalog."""
        self.catalog_name = catalog_name
        self.warehouse_location = warehouse_location
        self.spark = self._create_spark_session()

    def _create_spark_session(self) -> SparkSession:
        """Create optimized Spark session for Iceberg operations."""
        builder = SparkSession.builder \
            .appName("IcebergMaintenanceToolkit") \
            .config("spark.sql.defaultCatalog", self.catalog_name) \
            .config("spark.sql.adaptive.enabled", "true") \
            .config("spark.sql.adaptive.coalescePartitions.enabled", "true") \
            .config("spark.sql.iceberg.vectorization.enabled", "true")

        if self.warehouse_location:
            builder = builder.config(f"spark.sql.catalog.{self.catalog_name}.warehouse",
                                   self.warehouse_location)

        return builder.getOrCreate()

    def list_tables(self, database: str = "default") -> List[str]:
        """List all Iceberg tables in the specified database."""
        try:
            tables_df = self.spark.sql(f"SHOW TABLES IN {self.catalog_name}.{database}")
            tables = [row.tableName for row in tables_df.collect()]
            logger.info(f"Found {len(tables)} tables in {database}")
            return tables
        except Exception as e:
            logger.error(f"Error listing tables: {e}")
            return []

    def get_table_info(self, table_name: str, database: str = "default") -> Dict:
        """Get comprehensive information about an Iceberg table."""
        full_table_name = f"{self.catalog_name}.{database}.{table_name}"

        try:
            # Basic table information
            df = self.spark.table(full_table_name)
            row_count = df.count()

            # Table metadata
            metadata_df = self.spark.sql(f"DESCRIBE EXTENDED {full_table_name}")
            metadata = {row.col_name: row.data_type for row in metadata_df.collect()}

            # Snapshots information
            snapshots_df = self.spark.sql(f"SELECT * FROM {full_table_name}.snapshots")
            snapshot_count = snapshots_df.count()

            # Data files information
            files_df = self.spark.sql(f"SELECT * FROM {full_table_name}.files")
            file_count = files_df.count()
            total_size = files_df.select(spark_sum("file_size_in_bytes")).collect()[0][0] or 0

            return {
                "table_name": full_table_name,
                "row_count": row_count,
                "file_count": file_count,
                "total_size_bytes": total_size,
                "total_size_gb": round(total_size / (1024**3), 2),
                "snapshot_count": snapshot_count,
                "schema": df.schema.jsonValue(),
                "last_updated": datetime.now().isoformat()
            }
        except Exception as e:
            logger.error(f"Error getting table info for {full_table_name}: {e}")
            return {}

    def migrate_from_snowflake(self, snowflake_table: str, iceberg_table: str,
                             database: str = "default",
                             partition_columns: List[str] = None,
                             batch_size: int = 100000) -> bool:
        """Migrate data from Snowflake to Iceberg with optimizations."""
        iceberg_full_name = f"{self.catalog_name}.{database}.{iceberg_table}"

        try:
            logger.info(f"Starting migration: {snowflake_table} -> {iceberg_full_name}")

            # Read source table schema
            source_df = self.spark.table(f"snowflake.{snowflake_table}")
            source_count = source_df.count()

            logger.info(f"Source table has {source_count} rows")

            # Create Iceberg table with partitioning if specified
            create_table_sql = f"CREATE TABLE IF NOT EXISTS {iceberg_full_name}"
            if partition_columns:
                partition_spec = ", ".join(partition_columns)
                create_table_sql += f" PARTITIONED BY ({partition_spec})"
            create_table_sql += f" AS SELECT * FROM snowflake.{snowflake_table} WHERE 1=0"

            self.spark.sql(create_table_sql)

            # Migrate data in batches if table is large
            if source_count > batch_size:
                logger.info(f"Large table detected. Migrating in batches of {batch_size}")
                # Add row_number for batching
                source_df_numbered = source_df.withColumn("migration_batch_id",
                                                        (col("row_number()").over(None) / batch_size).cast("int"))

                batch_count = (source_count // batch_size) + (1 if source_count % batch_size else 0)

                for batch_id in range(batch_count):
                    logger.info(f"Processing batch {batch_id + 1}/{batch_count}")
                    batch_df = source_df_numbered.filter(col("migration_batch_id") == batch_id).drop("migration_batch_id")
                    batch_df.writeTo(iceberg_full_name).append()
            else:
                # Migrate all data at once
                source_df.writeTo(iceberg_full_name).append()

            # Verify migration
            target_count = self.spark.table(iceberg_full_name).count()

            if source_count == target_count:
                logger.info(f"Migration successful: {target_count} rows migrated")
                return True
            else:
                logger.error(f"Migration verification failed: source={source_count}, target={target_count}")
                return False

        except Exception as e:
            logger.error(f"Migration failed: {e}")
            return False

    def optimize_table(self, table_name: str, database: str = "default",
                      target_file_size: str = "128MB") -> bool:
        """Optimize an Iceberg table by rewriting small files."""
        full_table_name = f"{self.catalog_name}.{database}.{table_name}"

        try:
            logger.info(f"Optimizing table: {full_table_name}")

            # Get current file statistics
            files_df = self.spark.sql(f"SELECT * FROM {full_table_name}.files")
            file_count_before = files_df.count()
            avg_size_before = files_df.select(spark_sum("file_size_in_bytes") / count("*")).collect()[0][0]

            # Rewrite data files
            rewrite_sql = f"""
                CALL {self.catalog_name}.system.rewrite_data_files(
                    table => '{database}.{table_name}',
                    options => map('target-file-size-bytes', '{target_file_size}')
                )
            """
            self.spark.sql(rewrite_sql)

            # Get updated statistics
            files_df_after = self.spark.sql(f"SELECT * FROM {full_table_name}.files")
            file_count_after = files_df_after.count()
            avg_size_after = files_df_after.select(spark_sum("file_size_in_bytes") / count("*")).collect()[0][0]

            logger.info(f"Optimization complete:")
            logger.info(f"  Files: {file_count_before} -> {file_count_after}")
            logger.info(f"  Avg size: {avg_size_before/1024/1024:.1f}MB -> {avg_size_after/1024/1024:.1f}MB")

            return True
        except Exception as e:
            logger.error(f"Optimization failed for {full_table_name}: {e}")
            return False

    def expire_snapshots(self, table_name: str, database: str = "default",
                        days_to_keep: int = 7) -> bool:
        """Expire old snapshots to free up storage."""
        full_table_name = f"{self.catalog_name}.{database}.{table_name}"

        try:
            logger.info(f"Expiring snapshots older than {days_to_keep} days for {full_table_name}")

            # Get current snapshot count
            snapshots_before = self.spark.sql(f"SELECT * FROM {full_table_name}.snapshots").count()

            # Expire snapshots
            expire_sql = f"""
                CALL {self.catalog_name}.system.expire_snapshots(
                    table => '{database}.{table_name}',
                    older_than => INTERVAL {days_to_keep} DAYS
                )
            """
            self.spark.sql(expire_sql)

            # Get updated snapshot count
            snapshots_after = self.spark.sql(f"SELECT * FROM {full_table_name}.snapshots").count()

            logger.info(f"Expired {snapshots_before - snapshots_after} snapshots")

            return True
        except Exception as e:
            logger.error(f"Snapshot expiration failed for {full_table_name}: {e}")
            return False

    def remove_orphan_files(self, table_name: str, database: str = "default",
                          days_threshold: int = 3) -> bool:
        """Remove orphan files not referenced by any snapshots."""
        full_table_name = f"{self.catalog_name}.{database}.{table_name}"

        try:
            logger.info(f"Removing orphan files older than {days_threshold} days for {full_table_name}")

            orphan_sql = f"""
                CALL {self.catalog_name}.system.remove_orphan_files(
                    table => '{database}.{table_name}',
                    older_than => INTERVAL {days_threshold} DAYS
                )
            """
            result = self.spark.sql(orphan_sql)

            # Log results if available
            if result:
                orphan_count = result.collect()[0][0] if result.collect() else 0
                logger.info(f"Removed {orphan_count} orphan files")

            return True
        except Exception as e:
            logger.error(f"Orphan file removal failed for {full_table_name}: {e}")
            return False

    def analyze_table_performance(self, table_name: str, database: str = "default") -> Dict:
        """Analyze table performance characteristics."""
        full_table_name = f"{self.catalog_name}.{database}.{table_name}"

        try:
            logger.info(f"Analyzing performance for {full_table_name}")

            # File size analysis
            files_df = self.spark.sql(f"SELECT * FROM {full_table_name}.files")
            file_stats = files_df.select(
                count("*").alias("file_count"),
                spark_min("file_size_in_bytes").alias("min_size"),
                spark_max("file_size_in_bytes").alias("max_size"),
                spark_sum("file_size_in_bytes").alias("total_size"),
                (spark_sum("file_size_in_bytes") / count("*")).alias("avg_size")
            ).collect()[0]

            # Partition analysis
            partition_df = self.spark.sql(f"""
                SELECT partition, COUNT(*) as file_count, SUM(file_size_in_bytes) as partition_size
                FROM {full_table_name}.files
                GROUP BY partition
                ORDER BY partition_size DESC
                LIMIT 10
            """)

            # Snapshot analysis
            snapshots_df = self.spark.sql(f"SELECT * FROM {full_table_name}.snapshots")
            snapshot_stats = snapshots_df.select(
                count("*").alias("snapshot_count"),
                spark_max("committed_at").alias("latest_snapshot"),
                spark_min("committed_at").alias("oldest_snapshot")
            ).collect()[0]

            return {
                "table_name": full_table_name,
                "file_statistics": {
                    "count": file_stats.file_count,
                    "min_size_mb": round(file_stats.min_size / 1024 / 1024, 2),
                    "max_size_mb": round(file_stats.max_size / 1024 / 1024, 2),
                    "avg_size_mb": round(file_stats.avg_size / 1024 / 1024, 2),
                    "total_size_gb": round(file_stats.total_size / 1024 / 1024 / 1024, 2)
                },
                "snapshot_statistics": {
                    "count": snapshot_stats.snapshot_count,
                    "latest": snapshot_stats.latest_snapshot,
                    "oldest": snapshot_stats.oldest_snapshot
                },
                "recommendations": self._get_optimization_recommendations(file_stats)
            }

        except Exception as e:
            logger.error(f"Performance analysis failed for {full_table_name}: {e}")
            return {}

    def _get_optimization_recommendations(self, file_stats) -> List[str]:
        """Generate optimization recommendations based on file statistics."""
        recommendations = []

        avg_size_mb = file_stats.avg_size / 1024 / 1024

        if avg_size_mb < 64:  # Files smaller than 64MB
            recommendations.append("Consider running optimize_table() to merge small files")

        if file_stats.file_count > 1000:
            recommendations.append("High file count detected - table would benefit from optimization")

        if file_stats.max_size / file_stats.min_size > 100:  # Large size variance
            recommendations.append("Large file size variance - consider partitioning strategy review")

        return recommendations

    def run_full_maintenance(self, table_name: str, database: str = "default") -> Dict:
        """Run comprehensive maintenance on a table."""
        logger.info(f"Running full maintenance on {database}.{table_name}")

        results = {
            "table": f"{database}.{table_name}",
            "timestamp": datetime.now().isoformat(),
            "operations": {}
        }

        # 1. Analyze current state
        logger.info("Step 1: Analyzing table performance")
        results["operations"]["analysis"] = self.analyze_table_performance(table_name, database)

        # 2. Optimize data files
        logger.info("Step 2: Optimizing data files")
        results["operations"]["optimize"] = self.optimize_table(table_name, database)

        # 3. Expire old snapshots
        logger.info("Step 3: Expiring old snapshots")
        results["operations"]["expire_snapshots"] = self.expire_snapshots(table_name, database)

        # 4. Remove orphan files
        logger.info("Step 4: Removing orphan files")
        results["operations"]["remove_orphans"] = self.remove_orphan_files(table_name, database)

        # 5. Final analysis
        logger.info("Step 5: Final performance analysis")
        results["operations"]["final_analysis"] = self.analyze_table_performance(table_name, database)

        logger.info("Full maintenance completed")
        return results

def main():
    """Main CLI entry point."""
    parser = argparse.ArgumentParser(description="Iceberg Maintenance Toolkit")
    parser.add_argument("--catalog", default="glue_catalog",
                       help="Catalog name (default: glue_catalog)")
    parser.add_argument("--database", default="default",
                       help="Database name (default: default)")

    subparsers = parser.add_subparsers(dest="command", help="Available commands")

    # List tables command
    list_parser = subparsers.add_parser("list", help="List all tables")

    # Table info command
    info_parser = subparsers.add_parser("info", help="Get table information")
    info_parser.add_argument("table", help="Table name")

    # Migration command
    migrate_parser = subparsers.add_parser("migrate", help="Migrate data from Snowflake")
    migrate_parser.add_argument("source", help="Source Snowflake table (schema.table)")
    migrate_parser.add_argument("target", help="Target Iceberg table name")
    migrate_parser.add_argument("--partitions", nargs="+", help="Partition columns")
    migrate_parser.add_argument("--batch-size", type=int, default=100000, help="Batch size for large tables")

    # Optimize command
    optimize_parser = subparsers.add_parser("optimize", help="Optimize table")
    optimize_parser.add_argument("table", help="Table name")
    optimize_parser.add_argument("--target-size", default="128MB", help="Target file size")

    # Expire snapshots command
    expire_parser = subparsers.add_parser("expire", help="Expire old snapshots")
    expire_parser.add_argument("table", help="Table name")
    expire_parser.add_argument("--days", type=int, default=7, help="Days to keep")

    # Remove orphans command
    orphan_parser = subparsers.add_parser("orphans", help="Remove orphan files")
    orphan_parser.add_argument("table", help="Table name")
    orphan_parser.add_argument("--days", type=int, default=3, help="Days threshold")

    # Analyze command
    analyze_parser = subparsers.add_parser("analyze", help="Analyze table performance")
    analyze_parser.add_argument("table", help="Table name")

    # Full maintenance command
    maintenance_parser = subparsers.add_parser("maintenance", help="Run full maintenance")
    maintenance_parser.add_argument("table", help="Table name")

    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        return

    # Initialize toolkit
    toolkit = IcebergMaintenanceToolkit(catalog_name=args.catalog)

    try:
        if args.command == "list":
            tables = toolkit.list_tables(args.database)
            print(f"Tables in {args.database}:")
            for table in tables:
                print(f"  {table}")

        elif args.command == "info":
            info = toolkit.get_table_info(args.table, args.database)
            if info:
                print(f"Table Information: {info['table_name']}")
                print(f"  Rows: {info['row_count']:,}")
                print(f"  Files: {info['file_count']:,}")
                print(f"  Size: {info['total_size_gb']} GB")
                print(f"  Snapshots: {info['snapshot_count']}")

        elif args.command == "migrate":
            success = toolkit.migrate_from_snowflake(
                args.source, args.target, args.database,
                args.partitions, args.batch_size
            )
            print(f"Migration {'successful' if success else 'failed'}")

        elif args.command == "optimize":
            success = toolkit.optimize_table(args.table, args.database, args.target_size)
            print(f"Optimization {'successful' if success else 'failed'}")

        elif args.command == "expire":
            success = toolkit.expire_snapshots(args.table, args.database, args.days)
            print(f"Snapshot expiration {'successful' if success else 'failed'}")

        elif args.command == "orphans":
            success = toolkit.remove_orphan_files(args.table, args.database, args.days)
            print(f"Orphan file removal {'successful' if success else 'failed'}")

        elif args.command == "analyze":
            analysis = toolkit.analyze_table_performance(args.table, args.database)
            if analysis:
                print(f"Performance Analysis: {analysis['table_name']}")
                fs = analysis['file_statistics']
                print(f"  File Count: {fs['count']:,}")
                print(f"  Avg File Size: {fs['avg_size_mb']:.1f} MB")
                print(f"  Total Size: {fs['total_size_gb']:.2f} GB")
                if analysis['recommendations']:
                    print("  Recommendations:")
                    for rec in analysis['recommendations']:
                        print(f"    - {rec}")

        elif args.command == "maintenance":
            results = toolkit.run_full_maintenance(args.table, args.database)
            print(f"Full maintenance completed for {results['table']}")
            print(f"Timestamp: {results['timestamp']}")

    except Exception as e:
        logger.error(f"Command failed: {e}")
        sys.exit(1)
    finally:
        toolkit.spark.stop()

if __name__ == "__main__":
    main()