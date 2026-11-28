alter table compliance_work.storage_connections
  add constraint storage_connections_provider_destination_unique unique (provider, destination_ref);
