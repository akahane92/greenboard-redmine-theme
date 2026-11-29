# frozen_string_literal: true

get 'greenboard/migrations', to: 'greenboard_migrations#index', as: 'greenboard_migrations'
post 'greenboard/migrations', to: 'greenboard_migrations#create'
get 'greenboard/migrations/export', to: 'greenboard_migrations#export', as: 'greenboard_migrations_export'
get 'greenboard/migrations/:id', to: 'greenboard_migrations#show', as: 'greenboard_migration', id: /[0-9a-f]{16}/
post 'greenboard/migrations/:id/run', to: 'greenboard_migrations#run', as: 'run_greenboard_migration', id: /[0-9a-f]{16}/
delete 'greenboard/migrations/:id', to: 'greenboard_migrations#destroy', id: /[0-9a-f]{16}/
