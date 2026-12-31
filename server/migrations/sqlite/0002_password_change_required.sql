alter table users
    add column password_change_required integer not null default false;
