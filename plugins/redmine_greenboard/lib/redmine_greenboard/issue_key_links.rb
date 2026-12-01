# frozen_string_literal: true

module RedmineGreenboard
  # "DEMO-5" opens issue DEMO-5 (refs #75): typed into the search box (Redmine already jumps for
  # "#123"), or as a URL, /issues/DEMO-5, which redirects to the issue's own /issues/<id>.
  module IssueKeyLinks
    module SearchPatch
      def index
        unless api_request?
          id = IssueKeys.issue_id_for(params[:q])
          issue = id && Issue.visible.find_by(id: id)
          return redirect_to(issue_path(issue)) if issue
        end
        super
      end
    end

    module IssuesPatch
      private

      def find_issue
        key = params[:id].to_s
        if action_name == 'show' && request.get? && params[:format].blank? && !key.match?(/\A\d+\z/)
          id = IssueKeys.issue_id_for(key)
          # Redmine itself checks whether the user may see it there
          return redirect_to(issue_path(id)) if id
        end
        super
      end
    end
  end
end
