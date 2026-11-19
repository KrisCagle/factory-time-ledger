# Rebuilds today's Harvest drafts after each Scarif sync, so the drafts page is
# current when you open it and you only review and approve. It's the same as
# pressing "Refresh drafts": approved and sent drafts are never changed.
#
# Only the person the Scarif token belongs to is refreshed, since the tickets
# the sync brings in are theirs.
class DraftRefresh
  def self.call(setting: LedgerSetting.current, date: Date.current)
    email = setting.scarif_user_email.presence or return nil
    person = Person.find_by(email: email.downcase) or return nil

    DayAttribution.new(person:, date:, setting:).write_drafts!
  end
end
