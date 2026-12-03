-- Applied to the live project 2026-12-03 (security fix).
-- New requests: must be pending, for a shareable book you don't own.
drop policy if exists book_requests_insert_own on public.book_requests;
create policy book_requests_insert_own on public.book_requests
  for insert to authenticated
  with check (
    requester_id = (select auth.uid())
    and status = 'pending'
    and responded_at is null
    and exists (
      select 1 from public.library_items li
      where li.id = library_item_id
        and li.shareable
        and li.owner_id <> (select auth.uid())
    )
  );

-- Updates: only the book's owner can accept/decline; the requester can only cancel.
-- Who/what the request is for can't be changed. Service-role edits (no auth.uid()) pass.
create or replace function public.guard_book_request_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
begin
  if v_uid is null then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.requester_id is distinct from old.requester_id
     or new.library_item_id is distinct from old.library_item_id
     or new.group_key is distinct from old.group_key
     or new.created_at is distinct from old.created_at then
    raise exception 'Only the status of a book request can be changed';
  end if;

  if new.status is distinct from old.status then
    select li.owner_id into v_owner from public.library_items li where li.id = old.library_item_id;
    if v_uid = v_owner then
      if new.status not in ('accepted', 'declined') or old.status = 'cancelled' then
        raise exception 'The book owner can only accept or decline an open request';
      end if;
    elsif v_uid = old.requester_id then
      if new.status <> 'cancelled' then
        raise exception 'You can only cancel your own request';
      end if;
    else
      raise exception 'Not allowed to change this request';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.guard_book_request_update() from public, anon, authenticated;

drop trigger if exists guard_book_request_update on public.book_requests;
create trigger guard_book_request_update
  before update on public.book_requests
  for each row execute function public.guard_book_request_update();
