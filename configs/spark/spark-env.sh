#!/usr/bin/env bash

# Java settings
export JAVA_HOME=/usr/lib/jvm/java-11-amazon-corretto

# Spark settings
export SPARK_HOME=/usr/lib/spark
export SPARK_CONF_DIR=/etc/spark/conf
export SPARK_LOG_DIR=/var/log/spark
export SPARK_PID_DIR=/var/run/spark
export SPARK_IDENT_STRING=spark

# Hadoop settings
export HADOOP_HOME=/usr/lib/hadoop
export HADOOP_CONF_DIR=/etc/hadoop/conf
export YARN_CONF_DIR=/etc/hadoop/conf

# AWS and S3 settings
export AWS_DEFAULT_REGION=us-east-1
export AWS_REGION=us-east-1

# Memory settings for Spark driver
export SPARK_DRIVER_MEMORY=2g
export SPARK_DRIVER_OPTS="-Dlog4j.configuration=file:/etc/spark/conf/log4j.properties"

# History server settings
export SPARK_HISTORY_OPTS="$SPARK_HISTORY_OPTS -Dspark.history.ui.port=18080"
export SPARK_HISTORY_OPTS="$SPARK_HISTORY_OPTS -Dspark.history.fs.logDirectory=s3://BUCKET_NAME/spark-logs/"
export SPARK_HISTORY_OPTS="$SPARK_HISTORY_OPTS -Dspark.history.fs.update.interval=10s"
export SPARK_HISTORY_OPTS="$SPARK_HISTORY_OPTS -Dspark.history.ui.maxApplications=500"

# Thrift server settings
export SPARK_THRIFT_SERVER_OPTS="$SPARK_THRIFT_SERVER_OPTS -Dhive.metastore.uris=thrift://localhost:9083"

# Python settings for PySpark
export PYSPARK_PYTHON=/usr/bin/python3
export PYSPARK_DRIVER_PYTHON=/usr/bin/python3

# Additional JVM options
export SPARK_DAEMON_JAVA_OPTS="$SPARK_DAEMON_JAVA_OPTS -Dlog4j.configuration=file:/etc/spark/conf/log4j.properties"

# Classpath additions for Iceberg
export SPARK_DIST_CLASSPATH="$SPARK_DIST_CLASSPATH:/usr/lib/iceberg/lib/*"
export SPARK_DIST_CLASSPATH="$SPARK_DIST_CLASSPATH:/usr/share/aws/aws-java-sdk/*"
export SPARK_DIST_CLASSPATH="$SPARK_DIST_CLASSPATH:/usr/share/aws/emr/emrfs/conf"
export SPARK_DIST_CLASSPATH="$SPARK_DIST_CLASSPATH:/usr/share/aws/emr/emrfs/lib/*"
export SPARK_DIST_CLASSPATH="$SPARK_DIST_CLASSPATH:/usr/share/aws/emr/emrfs/auxlib/*"

# Hive configuration
export HIVE_HOME=/usr/lib/hive
export HIVE_CONF_DIR=/etc/hive/conf

# Set ulimits for better performance
ulimit -n 65536
ulimit -u 32768