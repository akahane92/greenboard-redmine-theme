# frozen_string_literal: true

# Issue keys with per-project numbers for the theme (refs #75).
#   GET /greenboard/issue_keys?ids=1,2,3 -> { "1": "DEMO-1", ... } (only issues the user can see)
class GreenboardIssueKeysController < ApplicationController
  MAX_IDS = 200

  def index
    ids = params[:ids].to_s.split(',').first(MAX_IDS)
    render json: RedmineGreenboard::IssueKeys.visible_keys_for(ids)
  end
end
