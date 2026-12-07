begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(1);

do $$
declare
  client uuid := gen_random_uuid();
  firm uuid := gen_random_uuid();
  entity uuid := gen_random_uuid();
  engagement uuid := gen_random_uuid();
  scope uuid := gen_random_uuid();
  owner uuid := gen_random_uuid();
  preparer uuid := gen_random_uuid();
  reviewer uuid := gen_random_uuid();
  outsider uuid := gen_random_uuid();
  tax uuid := gen_random_uuid();
  vat uuid := gen_random_uuid();
  schedule uuid := gen_random_uuid();
  audit uuid := gen_random_uuid();
  procedure_id uuid := gen_random_uuid();
  task uuid := gen_random_uuid();
  message_id uuid := gen_random_uuid();
  objective uuid := gen_random_uuid();
  trial_record compliance_work.document_versions;
  report compliance_work.document_versions;
  acknowledgement compliance_work.document_versions;
  extra_version compliance_work.document_versions;
  checklist_item uuid;
  current_paye uuid;
  old_period_start date := '2025-01-01';
  old_period_end date := '2025-01-31';
  actual_date date := '2025-02-07';
  work_due date := (now() at time zone 'Africa/Nairobi')::date + 1;
  payload jsonb;
  data jsonb;
begin
  insert into auth.users(id,email) values(owner,'owner@example.invalid'),(preparer,'prepare@example.invalid'),
    (reviewer,'review@example.invalid'),(outsider,'outside@example.invalid');
  insert into public.organisations(id,kind,name) values(client,'client','Client'),(firm,'firm','Firm');
  insert into public.memberships(organisation_id,organisation_kind,user_id,role) values
    (client,'client',owner,'client_owner'),(firm,'firm',preparer,'firm_partner_owner'),(firm,'firm',reviewer,'firm_partner_owner');
  insert into public.legal_entities(id,organisation_id,name) values(entity,client,'Client Entity');
  insert into public.client_engagements(id,client_organisation_id,firm_organisation_id,service_scope,status,starts_at,approved_at)
  values(engagement,client,firm,'Audit and tax','approved',now() - interval '1 day',now() - interval '1 day');
  insert into public.client_engagement_scopes(id,engagement_id,client_organisation_id,firm_organisation_id,legal_entity_id,allows_document_review)
  values(scope,engagement,client,firm,entity,true);
  insert into public.client_engagement_assignments(scope_id,engagement_id,client_organisation_id,firm_organisation_id,user_id)
  values(scope,engagement,client,firm,preparer),(scope,engagement,client,firm,reviewer);

  select * into trial_record from compliance_work.register_document(client,entity,old_period_start,old_period_end,'trial.csv',owner);
  select * into report from compliance_work.register_document(client,entity,old_period_start,old_period_end,'report.csv',owner);
  select * into acknowledgement from compliance_work.register_document(client,entity,old_period_start,old_period_end,'ack.csv',owner);
  select * into extra_version from compliance_work.register_document(client,entity,old_period_start,old_period_end,'extra.csv',owner);
  insert into storage.objects(bucket_id,name,metadata)
    select 'compliance-evidence',v.object_key,'{"size":12,"mimetype":"text/csv"}'
    from compliance_work.document_versions v where v.id in (trial_record.id,report.id,acknowledgement.id,extra_version.id);
  update compliance_work.document_versions v set uploaded_at = now(),size_bytes = 12,content_type = 'text/csv'
    where v.id in (trial_record.id,report.id,acknowledgement.id,extra_version.id);
  update compliance_work.documents set document_type_id =
    (select id from compliance_work.workspace_document_types where template_key = 'paye_return')
    where id in (report.document_id,extra_version.document_id);
  perform public.review_firm_document(reviewer,firm,engagement,report.id,'approved',null);
  perform public.review_firm_document(reviewer,firm,engagement,extra_version.id,'approved',null);

  perform set_config('request.jwt.claim.sub',preparer::text,true);
  payload := jsonb_build_object('id',tax,'engagement_id',engagement,'entity_id',entity,'tax_type','PAYE',
    'period_start',old_period_start,'period_end',old_period_end,'due_on',work_due);
  select (public.change_engagement_delivery(firm,'tax_create',payload) ->> 'id')::uuid into current_paye;
  assert current_paye = tax, 'Firm creates a shared PAYE period';
  assert (public.change_engagement_delivery(firm,'tax_create',payload || jsonb_build_object('id',gen_random_uuid())) ->> 'id')::uuid = tax,
    'The same period is idempotent across accounts';
  payload := jsonb_build_object('id',tax,'engagement_id',engagement,'revision',0,
    'amount_due',0,'is_nil','true','note','Payroll reconciled','version_id',report.id);
  perform public.change_engagement_delivery(firm,'tax_submit',payload);
  begin
    perform public.change_engagement_delivery(firm,'tax_approve',payload || '{"revision":1}');
    raise exception 'Preparer approved their own period';
  exception when sqlstate 'PT403' then null;
  end;
  perform set_config('request.jwt.claim.sub',owner::text,true);
  assert public.read_engagement_delivery(client) #>> '{tax,0,status}' = 'review','Client and firm share the same filing state';
  assert jsonb_array_length(public.read_engagement_delivery(client) -> 'audits') = 0,'Firm workpapers are private';
  perform public.change_engagement_delivery(client,'tax_approve',jsonb_build_object('id',tax,'revision',1));
  perform set_config('request.jwt.claim.sub',preparer::text,true);
  perform public.change_engagement_delivery(firm,'tax_file',jsonb_build_object('id',tax,'engagement_id',engagement,'revision',2,
    'version_id',acknowledgement.id,'reference','KRA-TEST-ACK','actual_date',actual_date));

  perform set_config('request.jwt.claim.sub',reviewer::text,true);
  perform public.change_engagement_delivery(firm,'tax_schedule',jsonb_build_object('id',schedule,'engagement_id',engagement,
    'entity_id',entity,'tax_type','VAT','period_start',old_period_start,'cadence_months',1,
    'due_month_after_start',1,'due_day',20,'rule_source','Approved synthetic testing rule'));
  perform set_config('request.jwt.claim.sub',preparer::text,true);
  perform public.change_engagement_delivery(firm,'tax_generate',jsonb_build_object('id',vat,'schedule_id',schedule,
    'engagement_id',engagement,'entity_id',entity,'period_start',old_period_start));
  assert (select due_on from compliance_work.tax_filings where id = vat) = date '2025-02-20','Approved schedule generates the intended date';
  perform public.change_engagement_delivery(firm,'tax_submit',jsonb_build_object('id',vat,'engagement_id',engagement,
    'revision',0,'amount_due',100,'note','VAT reconciled','version_id',report.id));
  perform set_config('request.jwt.claim.sub',reviewer::text,true);
  perform public.change_engagement_delivery(firm,'tax_approve',jsonb_build_object('id',vat,'engagement_id',engagement,'revision',1));
  perform set_config('request.jwt.claim.sub',preparer::text,true);
  perform public.change_engagement_delivery(firm,'tax_file',jsonb_build_object('id',vat,'engagement_id',engagement,'revision',2,
    'version_id',acknowledgement.id,'reference','VAT-TEST-ACK','actual_date',actual_date));
  perform public.change_engagement_delivery(firm,'tax_pay',jsonb_build_object('id',vat,'engagement_id',engagement,'revision',3,
    'version_id',extra_version.id,'reference','VAT-TEST-PAID','actual_date',actual_date));
  assert (select payment_reference from compliance_work.tax_filings where id = vat) = 'VAT-TEST-PAID',
    'Payment proof is recorded separately from the filing acknowledgement';

  perform public.change_objective_workspaces(firm,'create',jsonb_build_object('id',objective,'engagement_id',engagement,'entity_id',entity,
    'title','Audit evidence','template','custom','period_start',old_period_start,'period_end',old_period_end,'due_on',work_due));
  perform public.change_objective_workspaces(firm,'add_item',jsonb_build_object('id',objective,'purpose','evidence',
    'type_id',(select id from compliance_work.workspace_document_types where template_key = 'paye_return')));
  select id into checklist_item from compliance_work.objective_workspace_items where objective_id = objective;
  payload := jsonb_build_object('id',objective,'item_id',checklist_item);
  begin
    perform public.change_objective_workspaces(firm,'link',payload || jsonb_build_object('version_id',trial_record.id));
    raise exception 'Wrong document type linked';
  exception when sqlstate 'PT409' then null;
  end;
  perform public.change_objective_workspaces(firm,'link',payload || jsonb_build_object('version_id',report.id));
  perform public.change_objective_delivery(firm,'add_evidence',payload || jsonb_build_object('version_id',extra_version.id));
  assert public.read_objective_delivery(firm) #>> array[checklist_item::text,'0','approved'] = 'true','Additional evidence remains scoped';
  assert public.read_engagement_work(firm,engagement,'calendar','all','objective',date_trunc('month',work_due)::date)->'items'
    @> jsonb_build_array(jsonb_build_object('id',objective)), 'Objective deadline appears on the firm calendar';
  perform public.change_objective_workspaces(firm,'complete',jsonb_build_object('id',objective));
  assert exists (select from compliance_work.objective_document_events where objective_id = objective and version_id = extra_version.id and action = 'used'),
    'Closeout records the exact additional evidence version';

  perform public.change_engagement_delivery(firm,'audit_create',jsonb_build_object('id',audit,'engagement_id',engagement,'entity_id',entity,
    'title','Financial audit','period_start',old_period_start,'period_end',old_period_end,'due_on',work_due));
  perform public.change_engagement_delivery(firm,'audit_plan',jsonb_build_object('id',audit,'revision',0,'accepted','true',
    'independence','No conflicts identified','plan','Test revenue recognition','materiality',1000));
  perform public.change_engagement_delivery(firm,'audit_trial_balance',jsonb_build_object('id',audit,'revision',1,'version_id',trial_record.id,
    'accounts','[{"account":"Cash","debit":"50","credit":"0"},{"account":"Capital","debit":"0","credit":"50"}]'::jsonb));
  perform public.change_engagement_delivery(firm,'procedure_create',jsonb_build_object('id',audit,'revision',2,'procedure_id',procedure_id,
    'title','Review revenue cutoff','risk','Misstatement','assignee','prepare@example.invalid','due_on',work_due));
  perform public.change_engagement_delivery(firm,'procedure_result',jsonb_build_object('id',audit,'revision',0,'procedure_id',procedure_id,
    'result','Compared samples to invoices','version_id',report.id));
  perform public.change_engagement_delivery(firm,'audit_submit',jsonb_build_object('id',audit,'revision',2,'conclusion','Testing complete'));
  perform set_config('request.jwt.claim.sub',reviewer::text,true);
  perform public.change_engagement_delivery(firm,'audit_sign',jsonb_build_object('id',audit,'revision',3,'version_id',report.id,'retained_until',work_due+500));
  assert public.read_delivery_archive(firm,audit) #>> '{0,record,issued_report,version_id}' = report.id::text,'Closeout pins the issued report';

  perform public.send_workspace_message_version(firm,engagement,scope,message_id,'Please review the report',report.document_id,report.id);
  perform public.change_engagement_delivery(firm,'action_create',jsonb_build_object('id',task,'scope_id',scope,'title','Read report',
    'message_id',message_id,'assignee','owner@example.invalid','due_on',work_due));
  perform set_config('request.jwt.claim.sub',owner::text,true);
  data := public.read_workspace_conversation_messages(client,null,scope);
  assert data #>> '{items,0,attachment,version_id}' = report.id::text,'Messages preserve the attached version';
  assert (public.read_workspace_conversations(client,null) #>> '{0,unread}')::int = 1,'New incoming message is unread';
  perform public.mark_workspace_conversation_read(client,null,scope,message_id);
  assert (public.read_workspace_conversations(client,null) #>> '{0,unread}')::int = 0,'Reading the message clears its marker';
  perform public.change_engagement_delivery(client,'action_complete',jsonb_build_object('id',task,'resolution','Report reviewed'));
  assert public.read_engagement_delivery(client) #>> '{actions,0,resolution}' = 'Report reviewed','Client completes their assigned action';

  update public.client_engagements set status = 'ended' where id = engagement;
  perform set_config('request.jwt.claim.sub',reviewer::text,true);
  assert jsonb_array_length(public.read_delivery_archive(firm,audit)) = 1,'Assigned reviewers can retrieve the signed archive after the engagement ends';
  assert public.delivery_archive_download(reviewer,firm,audit,report.id) #>> '{document,filename}' = 'report.csv','Archived downloads use the original version';
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  assert public.read_engagement_delivery(firm,engagement) -> 'tax' = '[]','Unassigned account cannot read tax filings';
  assert public.read_delivery_archive(firm,audit) = '[]','Unassigned account cannot read the audit archive';
end;
$$;

select pass('Firm and client workflow, access, evidence, deadlines, and historical archive');
select * from finish();
rollback;
