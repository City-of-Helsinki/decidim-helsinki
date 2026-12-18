# frozen_string_literal: true

namespace :maintenance do
  # Makes a backup of all attachments within the system with the attachment
  # details stored in JSON format.
  desc "Backs up all attachments into a single ZIP file with the attachment details."
  task :backup_attachments, [:export_path] => [:environment] do |_t, args|
    if args.export_path.blank?
      puts "Please provide an export path as the first argument."
      next
    end
    if File.exist?(args.export_path)
      puts "A file already exists at: #{args.export_path}"
      next
    end

    collection = Decidim::Attachment.order(:id).limit(10)
    count = collection.count
    puts "Exporting #{count} files..."
    Zip::File.open(args.export_path, create: true) do |zip|
      collection.each_with_index do |attachment, idx|
        puts "Exporting: #{attachment.id} (#{format("%.2f", 100 * (idx + 1).to_f / count)}%)"

        zip.mkdir(attachment.id.to_s)
        zip.get_output_stream("#{attachment.id}/details.json") do |f|
          details = {
            id: attachment.id,
            weight: attachment.weight,
            attachment_collection_id: attachment.attachment_collection_id,
            title: attachment.title,
            description: attachment.description,
            content_type: attachment.content_type,
            file_size: attachment.file_size,
            attached_to_id: attachment.attached_to_id,
            attached_to_type: attachment.attached_to_type,
            created_at: attachment.created_at.iso8601,
            updated_at: attachment.updated_at.iso8601
          }
          f.write(JSON.pretty_generate(details))
        end

        zip.get_output_stream("#{attachment.id}/#{attachment.file.filename}") do |f|
          f.write(attachment.file.download)
        end
      end
    end

    puts "Export file written to: #{args.export_path}"
  end

  # Use this task to remove image attachments from all participant submitted
  # resources.
  desc "Finds all attached images from old resources and removes them."
  task remove_image_attachments: [:environment] do
    puts "Removing image attachments from proposals..."
    Decidim::Component.where(manifest_name: "proposals").order(:id).each do |component|
      proposals = Decidim::Proposals::Proposal.where(component: component).order(:id)
      attachments = Decidim::Attachment.where(attached_to: proposals).where("content_type like ?", "image/%").order(:id)
      next if attachments.blank?

      puts "Destroying proposal attachments: #{attachments.map(&:id)}"
      attachments.each(&:destroy!)
    end

    puts "Removing image attachments from ideas..."
    Decidim::Component.where(manifest_name: "ideas").order(:id).each do |component|
      ideas = Decidim::Ideas::Idea.where(component: component).order(:id)
      attachments = Decidim::Attachment.where(attached_to: ideas).where("content_type like ?", "image/%").order(:id)
      next if attachments.blank?

      puts "Destroying idea attachments: #{attachments.map(&:id)}"
      attachments.each(&:destroy!)
    end

    puts "Removing image attachments from plans..."
    Decidim::Component.where(manifest_name: "plans").order(:id).each do |component|
      plans = Decidim::Plans::Plan.where(component: component).order(:id)
      sections = Decidim::Plans::Section.where(component: component, section_type: "field_attachments").order(:id)

      if sections.any?
        plans.each do |plan|
          attachment_ids = []
          Decidim::Plans::Content.where(plan: plan, section: sections).each do |content|
            next if content.body["attachment_ids"].blank?

            ids = content.body["attachment_ids"]
            target_ids = Decidim::Attachment.where(id: ids).where("content_type like ?", "image/%").pluck(:id)
            next if target_ids.blank?

            attachment_ids |= target_ids

            puts "Updating content for plan: #{plan.id}"
            content.body["attachment_ids"] = ids - target_ids
            content.save!(validate: false)
          end

          # In case there are attachments mapped to the plan that are not mapped
          # to any content section.
          attachment_ids |= plan.attachments.where("content_type like ?", "image/%").pluck(:id)
          next if attachment_ids.blank?

          attachments = Decidim::Attachment.where(id: attachment_ids).where("content_type like ?", "image/%").order(:id)
          next if attachments.blank?

          puts "Destroing plan attachments for plan #{plan.id}: #{attachments.map(&:id)}"
          attachments.each(&:destroy!)
        end
      end

      # Finally remove any remaining directly attached attachments that might
      # not be directly linked to any content entries.
      attachments = Decidim::Attachment.where(attached_to: plans).where("content_type like ?", "image/%").order(:id)
      next if attachments.blank?

      puts "Destroyinng remaining plan attachments: #{attachments.map(&:id)}"
      attachments.each(&:destroy!)
    end

    puts "Removed image attachments from all participant submitted resources."
  end
end
